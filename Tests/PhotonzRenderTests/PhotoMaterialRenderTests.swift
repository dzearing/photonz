import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
import PhotonzCore
@testable import PhotonzRender

/// A person's photo of a surface becomes a material: read where it is, made to
/// tile with no seam, its relief read from it, and laid on a model by box
/// projection in real units, under real light
/// (`materials-go-on-any-part-of-a-model-and-lie-on-i`).
@Suite("Photo materials, rendered", .serialized)
struct PhotoMaterialRenderTests {

    /// Writes `draw` into a PNG `w` by `h` in the temporary folder.
    static func photoFile(_ name: String, _ w: Int, _ h: Int,
                          _ draw: (_ x: Int, _ y: Int) -> (UInt8, UInt8, UInt8)) throws -> String {
        var bytes = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<h {
            for x in 0..<w {
                let (r, g, b) = draw(x, y)
                let i = (y * w + x) * 4
                bytes[i] = r; bytes[i + 1] = g; bytes[i + 2] = b
            }
        }
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let provider = try #require(CGDataProvider(data: Data(bytes) as CFData))
        let image = try #require(CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                                         space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                         provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("photonz-photo-\(name)-\(UUID().uuidString).png")
        let dest = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, image, nil)
        #expect(CGImageDestinationFinalize(dest))
        return url.path
    }

    /// Red on the left half, blue on the right: a photo whose repeat would
    /// show as a hard line.
    static func halves() throws -> String {
        try photoFile("halves", 64, 64) { x, _ in x < 32 ? (220, 30, 30) : (30, 40, 220) }
    }

    /// Light tiles with dark joints: a tiled floor seen from above.
    static func tiles() throws -> String {
        try photoFile("tiles", 64, 64) { x, y in (x % 32 < 3 || y % 32 < 3) ? (25, 25, 25) : (225, 220, 210) }
    }

    // MARK: Prepared

    @Test func aPhotoFileIsKeptOnceWithItsReliefAndItsPieces() throws {
        let path = try Self.photoFile("ramp", 80, 60) { x, y in
            (UInt8(40 + x * 2), UInt8(60 + y * 2), UInt8(200 - x))
        }
        defer { try? FileManager.default.removeItem(atPath: path) }
        let photo = try #require(PhotoMaterialLibrary().prepared(path))
        #expect(photo.width == 80 && photo.height == 60)
        #expect(photo.cell.x >= 32 && photo.cell.x < 72 && photo.cell.y >= 24 && photo.cell.y < 54, "\(photo.cell)")
        // Colour and relief, each with a border, and the pieces beside them.
        #expect(photo.sheet.width == 2 * (80 + 4) + 4 * photo.cell.x / 2 && photo.sheet.height >= 60 + 4)
        #expect(abs(photo.aspect - 0.75) < 1e-9)
    }

    @Test func coursesThatDoNotFillThePhotoAreStillAGrid() throws {
        // Courses 27 pixels high in a photo of 200, their bricks of odd
        // widths and shades, as a wall is photographed: pieces have to move by
        // whole courses, or one is cut thin. Across there is no step.
        var seed: UInt32 = 7
        func next() -> Int { seed = seed &* 1_664_525 &+ 1_013_904_223; return Int(seed >> 16) }
        var pixels = PhotoPixels(width: 240, height: 200, rgb: [Float](repeating: 0.75, count: 240 * 200 * 3))
        for row in 0..<8 {
            var x = -(next() % 30)
            while x < 240 {
                let wide = 22 + next() % 40, shade = 0.12 + Float(next() % 100) / 500
                for y in (row * 27 + 4)..<(row * 27 + 27) where y < 200 {
                    for k in 4..<wide where (0..<240).contains(x + k) {
                        for c in 0..<3 { pixels.rgb[(y * 240 + x + k) * 3 + c] = shade + Float((k * 7 + y * 13) % 11) / 200 }
                    }
                }
                x += wide
            }
        }
        let grid = PhotoMaterialLibrary.grid(pixels)
        #expect(abs(grid.y * 200 - 27) < 0.6 && grid.x == 0, "\(grid)")
    }

    @Test func theSheetsBorderIsThePhotosOwnEdge() throws {
        let path = try Self.halves()
        defer { try? FileManager.default.removeItem(atPath: path) }
        let photo = try #require(PhotoMaterialLibrary().prepared(path))
        let bytes = try #require(PhotoMaterialLibrary.rgba(photo.sheet))
        let sw = photo.sheet.width
        func px(_ x: Int, _ y: Int) -> SIMD3<Int> {
            let i = (y * sw + x) * 4
            return SIMD3(Int(bytes[i]), Int(bytes[i + 1]), Int(bytes[i + 2]))
        }
        let b = 2, w = photo.width
        for y in [b, b + 10, b + 40] {
            #expect(px(0, y) == px(b, y) && px(1, y) == px(b, y))
            #expect(px(b + w + 1, y) == px(b + w - 1, y))
        }
    }

    @Test func onlySoManyPhotosAreKept() throws {
        // Room for four of these; the one unused longest goes first.
        let library = PhotoMaterialLibrary(room: 4 * 48 * 48)
        var paths: [String] = []
        defer { for p in paths { try? FileManager.default.removeItem(atPath: p) } }
        for n in 0..<7 {
            paths.append(try Self.photoFile("many\(n)", 48, 48) { x, _ in (UInt8(x * 5), UInt8(n * 5), 80) })
            #expect(library.prepared(paths[n]) != nil)
        }
        #expect(library.kept == 4)
        // One let go is made again when it is asked for.
        #expect(library.prepared(paths[0]) != nil)
        #expect(library.kept == 4)
    }

    @Test func aBigPhotoIsKeptSharpAndWithinItsPixels() throws {
        let path = try Self.photoFile("big", 3000, 1000) { x, y in (UInt8((x / 8 % 2) * 200), UInt8(y / 4), 90) }
        defer { try? FileManager.default.removeItem(atPath: path) }
        let photo = try #require(PhotoMaterialLibrary().prepared(path))
        #expect(photo.width == 2048 && abs(photo.height - 683) <= 1, "\(photo.width) by \(photo.height)")
        #expect(photo.width * photo.height <= PhotoMaterialLibrary.mostPixels)
    }

    @Test func noFileIsNoPhoto() {
        #expect(PhotoMaterialLibrary().prepared("/nowhere/at/all.jpg") == nil)
    }

    @Test func aChangedFileIsReadAgain() throws {
        let path = try Self.halves()
        defer { try? FileManager.default.removeItem(atPath: path) }
        let library = PhotoMaterialLibrary()
        let first = try #require(library.prepared(path))
        // Rewritten all green, a second later so its date moves on.
        let green = try Self.photoFile("green", 32, 32) { _, _ in (20, 200, 40) }
        try FileManager.default.removeItem(atPath: path)
        try FileManager.default.moveItem(atPath: green, toPath: path)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: path)
        let second = try #require(library.prepared(path))
        #expect(first.mean.x > first.mean.y)
        #expect(second.mean.y > second.mean.x)
    }

    // MARK: Under real light

    static func photoMaterial(_ path: String, size: Double, contrast: Double = 1, relief: Double = 0) -> LitMaterial {
        let p = MaterialPattern(kind: .photo, size: size, contrast: contrast, relief: relief, photo: path)
        return NaturalMaterial.ceramic.material(tintHex: "#E8E4DC").laid(p, placement: nil)
    }

    /// Red less blue along x across the slab's top.
    static func redness(_ material: LitMaterial) throws -> [Double] {
        let lt = try #require(MaterialPatternRenderTests.renderer)
        let size = MaterialPatternRenderTests.size, camera = MaterialPatternRenderTests.camera
        let frame = try #require(lt.render(MaterialPatternRenderTests.scene(material), size: size,
                                           quality: MaterialPatternRenderTests.quality))
        MaterialPatternRenderTests.keep(frame.image)
        let shot = NaturalMaterialRenderTests.Shot(frame.image)
        return try stride(from: -0.25, through: 0.25, by: 0.0025).map { t in
            let at = try #require(camera.project(Vec3(t, MaterialPatternRenderTests.top, 0.02), in: size))
            let c = shot.at(Int(at.x.rounded()), Int(at.y.rounded()))
            return Double(c.x) - Double(c.z)
        }
    }

    @Test func aPhotoShowsOnTheSurfaceInItsOwnColours() throws {
        let path = try Self.halves()
        defer { try? FileManager.default.removeItem(atPath: path) }
        let reds = try Self.redness(Self.photoMaterial(path, size: 0.2))
        // Both halves of the photo are on the top: some of it reads red,
        // some blue, where the plain ceramic is neither.
        #expect(reds.contains { $0 > 0.25 }, "most red \(reds.max() ?? 0)")
        #expect(reds.contains { $0 < -0.25 }, "most blue \(reds.min() ?? 0)")
        let plain = try Self.redness(NaturalMaterial.ceramic.material(tintHex: "#E8E4DC"))
        #expect(plain.allSatisfy { abs($0) < 0.2 })
    }

    @Test func itsSizeIsInMetres() throws {
        // A photo 10 cm wide repeats twice as often over 50 cm as one 20 cm
        // wide: count the swaps between red and blue.
        let path = try Self.halves()
        defer { try? FileManager.default.removeItem(atPath: path) }
        func swaps(_ size: Double) throws -> Int {
            let r = try Self.redness(Self.photoMaterial(path, size: size))
            let signs = r.filter { abs($0) > 0.15 }.map { $0 > 0 }
            return zip(signs.dropFirst(), signs).filter { $0 != $1 }.count
        }
        // Round the middle the photo lies whole, one swap in it, and past it
        // the pieces go on swapping at the same size.
        let ten = try swaps(0.1), twenty = try swaps(0.2)
        #expect(twenty >= 2, "20 cm: \(twenty) swaps")
        #expect(Double(ten) >= Double(twenty) * 1.6, "10 cm: \(ten) swaps, 20 cm: \(twenty)")
    }

    @Test func aTurnSwingsThePhotoRoundOnTheTop() throws {
        // The halves photo changes colour across its width: level, the top
        // swaps red and blue along x and not along z; turned 90 degrees, the
        // other way round.
        let path = try Self.halves()
        defer { try? FileManager.default.removeItem(atPath: path) }
        func swaps(turn: Double, alongX: Bool) throws -> Int {
            let p = MaterialPattern(kind: .photo, size: 0.1, relief: 0, photo: path)
            let m = NaturalMaterial.ceramic.material(tintHex: "#E8E4DC")
                .laid(p, placement: turn == 0 ? nil : MaterialPlacement(turn: turn))
            let lt = try #require(MaterialPatternRenderTests.renderer)
            let size = MaterialPatternRenderTests.size, camera = MaterialPatternRenderTests.camera
            let frame = try #require(lt.render(MaterialPatternRenderTests.scene(m), size: size,
                                               quality: MaterialPatternRenderTests.quality))
            let shot = NaturalMaterialRenderTests.Shot(frame.image)
            let signs = try stride(from: -0.2, through: 0.2, by: 0.0025).compactMap { t -> Bool? in
                let at3 = alongX ? Vec3(t, MaterialPatternRenderTests.top, 0.03) : Vec3(0.03, MaterialPatternRenderTests.top, t)
                let at = try #require(camera.project(at3, in: size))
                let c = shot.at(Int(at.x.rounded()), Int(at.y.rounded()))
                let r = Double(c.x) - Double(c.z)
                return abs(r) > 0.15 ? r > 0 : nil
            }
            return zip(signs.dropFirst(), signs).filter { $0 != $1 }.count
        }
        // Laid in random patches (`materials-never-visibly-repeat-and-come-at-true`)
        // a patch's edge can swap it the other way too, but far less often.
        let levelX = try swaps(turn: 0, alongX: true), levelZ = try swaps(turn: 0, alongX: false)
        let turnedX = try swaps(turn: 90, alongX: true), turnedZ = try swaps(turn: 90, alongX: false)
        #expect(levelX >= 6 && levelX >= levelZ * 2, "level: \(levelX) along x, \(levelZ) along z")
        #expect(turnedZ >= 6 && turnedZ >= turnedX * 2, "turned: \(turnedZ) along z, \(turnedX) along x")
    }

    @Test func aMissingPhotoLeavesTheMaterialAsItIs() throws {
        let reds = try Self.redness(Self.photoMaterial("/nowhere/at/all.png", size: 0.2))
        #expect(reds.allSatisfy { abs($0) < 0.2 })
    }

    @Test func itsJointsCatchALowSun() throws {
        // Colour off (contrast 0), so only its relief can vary the light.
        let path = try Self.tiles()
        defer { try? FileManager.default.removeItem(atPath: path) }
        let low = Vec3(1, 0.25, 0.1)
        let flat = MaterialPatternRenderTests.spread(try MaterialPatternRenderTests.lumas(
            Self.photoMaterial(path, size: 0.2, contrast: 0, relief: 0), sun: low, along: MaterialPatternRenderTests.acrossX))
        let raised = MaterialPatternRenderTests.spread(try MaterialPatternRenderTests.lumas(
            Self.photoMaterial(path, size: 0.2, contrast: 0, relief: 0.002), sun: low, along: MaterialPatternRenderTests.acrossX))
        #expect(raised > flat * 2.5 && raised > 0.02, "relief spread \(raised) against flat \(flat)")
    }

    @Test func aDiagonalGrainKeepsItsWayInEveryPatch() throws {
        // Veined marble, brushed metal, a streaked wall: a photo whose grain
        // runs on a slant. Laid in random patches, every patch must keep that
        // slant; one mirrored across its width runs the other diagonal, and
        // the surface reads as herringbone (the blind realism score's pairs,
        // 2026-12-17). Uneven veins along x + y = constant, tiling on a 96 px
        // photo: uneven, so it is not taken for a grid of joints.
        let path = try Self.photoFile("slant", 96, 96) { x, y in
            let t = 2 * Double.pi * Double(x + y) / 96
            let v = UInt8(120 + 45 * sin(3 * t + 0.4) + 35 * sin(5 * t + 2.1) + 25 * sin(8 * t + 4.0))
            return (v, v, v)
        }
        defer { try? FileManager.default.removeItem(atPath: path) }
        let lt = try #require(MaterialPatternRenderTests.renderer)
        let camera = LitCamera(position: Vec3(0, 0.9, 0.06), target: Vec3(0, 0.1, 0), fieldOfView: 40)
        let slab = LitSolid.box(size: Vec3(0.7, 0.2, 0.7), at: .zero, material: Self.photoMaterial(path, size: 0.2),
                                name: "slab")
        let scene = LitScene(camera: camera, lights: [.sun(from: Vec3(0.2, 1, 0.3), intensity: 3)], solids: [slab],
                             ambient: 0.2)
        let size = CGSize(width: 640, height: 480)
        let frame = try #require(lt.render(scene, size: size, quality: MaterialPatternRenderTests.quality))
        MaterialPatternRenderTests.keep(frame.image)
        let shot = NaturalMaterialRenderTests.Shot(frame.image)
        func luma(_ p: Vec3) throws -> Double {
            let at = try #require(camera.project(p, in: size))
            let c = shot.at(Int(at.x.rounded()), Int(at.y.rounded()))
            return Double(c.x + c.y + c.z) / 3
        }
        // In each 4 cm window of the top, how much the light changes along one
        // diagonal against the other: along the grain it hardly changes.
        let top = MaterialPatternRenderTests.top, step = 0.004
        var ways: [Bool] = []
        for wx in stride(from: -0.16, through: 0.16, by: 0.04) {
            for wz in stride(from: -0.16, through: 0.16, by: 0.04) {
                var one = 0.0, other = 0.0
                for i in 0..<8 {
                    for j in 0..<8 {
                        let p = Vec3(wx + Double(i) * 0.005, top, wz + Double(j) * 0.005)
                        let here = try luma(p)
                        one += abs(try luma(p + Vec3(step, 0, step)) - here)
                        other += abs(try luma(p + Vec3(step, 0, -step)) - here)
                    }
                }
                guard max(one, other) > 0.5 else { continue }
                ways.append(one < other)
            }
        }
        let first = ways.filter { $0 }.count, second = ways.count - first
        #expect(ways.count >= 50, "windows with grain: \(ways.count)")
        #expect(min(first, second) <= ways.count / 20, "windows one way \(first), the other way \(second)")
    }

    @Test func aStandingFaceShowsThePhotoToo() throws {
        // The slab's front faces the camera's way: box projection gives it the
        // photo from the axis it faces, not a smear of one row.
        let path = try Self.halves()
        defer { try? FileManager.default.removeItem(atPath: path) }
        let lt = try #require(MaterialPatternRenderTests.renderer)
        let camera = LitCamera(position: Vec3(0, 0.05, 1.2), target: Vec3(0, 0, 0), fieldOfView: 40)
        let slab = LitSolid.box(size: Vec3(0.7, 0.2, 0.7), at: .zero, material: Self.photoMaterial(path, size: 0.1),
                                name: "slab")
        let scene = LitScene(camera: camera, lights: [.sun(from: Vec3(0.2, 0.6, 1), intensity: 3)], solids: [slab],
                             ambient: 0.2)
        let size = MaterialPatternRenderTests.size
        let frame = try #require(lt.render(scene, size: size, quality: MaterialPatternRenderTests.quality))
        MaterialPatternRenderTests.keep(frame.image)
        let shot = NaturalMaterialRenderTests.Shot(frame.image)
        let reds = try stride(from: -0.25, through: 0.25, by: 0.005).map { t -> Double in
            let at = try #require(camera.project(Vec3(t, 0, 0.35), in: size))
            let c = shot.at(Int(at.x.rounded()), Int(at.y.rounded()))
            return Double(c.x) - Double(c.z)
        }
        #expect(reds.contains { $0 > 0.2 } && reds.contains { $0 < -0.2 },
                "front reds \(reds.min() ?? 0) to \(reds.max() ?? 0)")
    }
}

/// With PHOTONZ_PHOTO_AUDIT naming a folder and PHOTONZ_PHOTO_INPUTS naming
/// photo files (comma separated), each photo is drawn on a box under real
/// light at two sizes, turned, and under a low sun with relief, and its
/// prepared sheet and a two by two repeat of it beside the photo's own repeat
/// are kept there: the pictures an audit shows. Nothing runs otherwise.
@Suite("Photo materials, audit pictures", .serialized)
struct PhotoMaterialAuditPictures {

    static func save(_ image: CGImage, _ url: URL) {
        guard let d = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(d, image, nil)
        CGImageDestinationFinalize(d)
    }

    /// Two by two copies of `pixels` (linear), as sRGB.
    static func repeated(_ p: PhotoPixels) -> CGImage? {
        let w = p.width * 2, h = p.height * 2
        var bytes = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<h {
            for x in 0..<w {
                let c = p.at(x, y)
                let i = (y * w + x) * 4
                bytes[i] = PhotoMaterialLibrary.srgbTable(c.x)
                bytes[i + 1] = PhotoMaterialLibrary.srgbTable(c.y)
                bytes[i + 2] = PhotoMaterialLibrary.srgbTable(c.z)
            }
        }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider,
                       decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    @Test func drawTheAuditPictures() throws {
        let env = ProcessInfo.processInfo.environment
        guard let folder = env["PHOTONZ_PHOTO_AUDIT"], let inputs = env["PHOTONZ_PHOTO_INPUTS"] else { return }
        let out = URL(fileURLWithPath: folder)
        let lt = try #require(MaterialPatternRenderTests.renderer)
        let quality = LightTransport.Quality(samples: 64, airSteps: 4, bounces: 2, samplesPerPass: 16)
        let size = CGSize(width: 640, height: 480)
        for path in inputs.split(separator: ",").map(String.init) {
            let name = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
            let photo = try #require(PhotoMaterialLibrary.shared.prepared(path))
            if let raw = PhotoMaterialLibrary.prepare(path).map({ _ in () }), raw == () {
                // The photo as taken, repeated, beside the tile made from it.
                let source = try #require(CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil))
                let image = try #require(CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: 1024,
                ] as CFDictionary))
                let pixels = try #require(PhotoMaterialLibrary.linearPixels(image))
                if let a = Self.repeated(pixels) { Self.save(a, out.appendingPathComponent("\(name)-repeat-as-taken.png")) }
                let laid = MaterialPattern(kind: .photo, size: 1, relief: 0, photo: path)
                if let b = PatternSwatch.render(laid, baseHex: "#FFFFFF", metres: CGSize(width: 2, height: 2 * photo.aspect),
                                                pixels: photo.width * 2) {
                    Self.save(b, out.appendingPathComponent("\(name)-laid.png"))
                }
                print("photo-audit \(name): seam as taken \(TileablePhoto.seamScore(pixels)), cell \(photo.cell)")
            }
            Self.save(photo.sheet, out.appendingPathComponent("\(name)-sheet.png"))
            let camera = LitCamera(position: Vec3(0.9, 0.75, 1.1), target: Vec3(0, 0.05, 0), fieldOfView: 40)
            let shots: [(String, Double, Double, Double, Vec3)] = [
                ("50cm", 0.5, 0, 0.001, Vec3(0.4, 1, 0.6)),
                ("20cm", 0.2, 0, 0.001, Vec3(0.4, 1, 0.6)),
                ("20cm-turned-90", 0.2, 90, 0.001, Vec3(0.4, 1, 0.6)),
                ("low-sun-relief-0", 0.5, 0, 0, Vec3(1, 0.18, 0.3)),
                ("low-sun-relief-4mm", 0.5, 0, 0.004, Vec3(1, 0.18, 0.3)),
            ]
            for (label, tile, turn, relief, sun) in shots {
                let p = MaterialPattern(kind: .photo, size: tile, relief: relief, photo: path)
                let m = NaturalMaterial.ceramic.material(tintHex: "#E8E4DC")
                    .laid(p, placement: turn == 0 ? nil : MaterialPlacement(turn: turn))
                let box = LitSolid.box(size: Vec3(0.8, 0.3, 0.6), at: .zero, material: m, name: "box")
                let scene = LitScene(camera: camera, lights: [.sun(from: sun, intensity: 3)], solids: [box], ambient: 0.12)
                let started = Date()
                let frame = try #require(lt.render(scene, size: size, quality: quality))
                print("photo-audit \(name) \(label): \(Int(Date().timeIntervalSince(started) * 1000)) ms")
                Self.save(frame.image, out.appendingPathComponent("\(name)-box-\(label).png"))
            }
        }
    }
}
