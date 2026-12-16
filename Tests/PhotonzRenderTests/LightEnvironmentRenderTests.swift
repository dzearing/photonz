import CoreGraphics
import Foundation
import ImageIO
import simd
import Testing
import UniformTypeIdentifiers
import PhotonzCore
@testable import PhotonzRender

/// The light all round a scene, rendered (`ambient-light-that-feels-natural-
/// a-studio-or-sky`): soft shadows where things meet, colour carried from one
/// surface onto the next, a studio's soft boxes in a steel ball, and the grain
/// a dome's light leaves smoothed away. Every place read is worked out in 3D
/// and projected with the scene's camera.
@Suite("Light all round, rendered", .serialized)
struct LightEnvironmentRenderTests {

    nonisolated(unsafe) static let renderer = LightTransport()
    static let size = CGSize(width: 480, height: 320)
    static let quality = LightTransport.Quality(samples: 24, airSteps: 8, bounces: 2, samplesPerPass: 8)

    /// A finished picture as linear red, green and blue.
    struct Shot {
        let width: Int, height: Int
        let rgb: [SIMD3<Float>]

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
            func lin(_ v: UInt8) -> Float {
                let c = Float(v) / 255
                return c <= 0.04045 ? c / 12.92 : powf((c + 0.055) / 1.055, 2.4)
            }
            rgb = (0..<(width * height)).map { i in
                SIMD3(lin(bytes[i * 4]), lin(bytes[i * 4 + 1]), lin(bytes[i * 4 + 2]))
            }
        }

        func at(_ x: Int, _ y: Int) -> SIMD3<Float> {
            rgb[min(max(y, 0), height - 1) * width + min(max(x, 0), width - 1)]
        }
        static func luma(_ c: SIMD3<Float>) -> Double { Double(0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z) }

        func mean(_ p: CGPoint, radius: Int = 2) -> SIMD3<Float> {
            var total = SIMD3<Float>(repeating: 0), n: Float = 0
            let cx = Int(p.x.rounded()), cy = Int(p.y.rounded())
            for y in (cy - radius)...(cy + radius) {
                for x in (cx - radius)...(cx + radius) { total += at(x, y); n += 1 }
            }
            return total / n
        }
    }

    static func render(_ scene: LitScene, quality: LightTransport.Quality = quality,
                       size: CGSize = size) throws -> (Shot, LightTransport.Frame) {
        let lt = try #require(renderer)
        let frame = try #require(lt.render(scene, size: size, quality: quality), "\(lt.lastFailure ?? "")")
        return (Shot(frame.image), frame)
    }

    /// Hue (0 to 1) and saturation of a linear colour, as the eye reads the
    /// picture (in sRGB).
    static func hueSaturation(_ c: SIMD3<Float>) -> (hue: Double, saturation: Double) {
        func enc(_ x: Float) -> Double {
            let v = Double(max(x, 0))
            return v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055
        }
        let r = enc(c.x), g = enc(c.y), b = enc(c.z)
        let mx = max(r, g, b), mn = min(r, g, b)
        let s = mx > 0 ? (mx - mn) / mx : 0
        var h = 0.0
        if mx > mn {
            if mx == r { h = (g - b) / (mx - mn) } else if mx == g { h = 2 + (b - r) / (mx - mn) } else { h = 4 + (r - g) / (mx - mn) }
            h /= 6
            if h < 0 { h += 1 }
        }
        return (h, s)
    }

    // MARK: Contact shadows

    static let ballRadius = 0.1
    static let contactCamera = LitCamera(position: Vec3(0, 0.33, 0.9), target: Vec3(0, 0.05, 0), fieldOfView: 30)

    /// A matte ball on a pale matte floor, lit by the dome alone.
    static func contactScene(_ env: LitEnvironment?) -> LitScene {
        let floor = LitMaterial(colorHex: "#D6D6D6", roughness: 0.95)
        let ball = LitMaterial(colorHex: "#9A9A9A", roughness: 0.9)
        let r = ballRadius
        return LitScene(camera: contactCamera, lights: [],
                        solids: [
                            .box(size: Vec3(8, 0.1, 8), at: Vec3(0, -0.05, 0), material: floor, name: "Floor"),
                            .box(size: Vec3(r * 2, r * 2, r * 2), at: Vec3(0, r, 0), bevel: r, material: ball,
                                 name: "Ball"),
                        ],
                        air: LitAir(density: 0, dust: 0), lens: LitLens(bloom: 0, flare: 0, exposure: 0),
                        ambient: 0.3, environment: env)
    }

    /// Where the floor is 2 cm under the ball (6 cm in front of where it
    /// touches), and a place 30 cm off to the side.
    static func contactPlaces() throws -> (near: CGPoint, far: CGPoint) {
        let r = ballRadius
        let rho = (r * r - (r - 0.02) * (r - 0.02)).squareRoot()
        let near = try #require(contactCamera.project(Vec3(0, 0, rho), in: size))
        let far = try #require(contactCamera.project(Vec3(0.3, 0, 0), in: size))
        return (near, far)
    }

    @Test func aBallUnderTheSkyAloneLeavesASoftDarkShadowWhereItMeetsTheFloor() throws {
        let (near, far) = try Self.contactPlaces()
        for kind in [LitEnvironment.Kind.overcast, .studio] {
            let (shot, _) = try Self.render(Self.contactScene(LitEnvironment(kind)))
            let n = Shot.luma(shot.mean(near, radius: 1)), f = Shot.luma(shot.mean(far, radius: 2))
            // At least 40 percent darker where the two nearly touch.
            #expect(n < f * 0.6, "\(kind): near \(n) far \(f)")
            #expect(f > 0.05, "\(kind): the dome lights the floor (\(f))")
        }
        // The even ambient the dome replaces left no shadow at all there.
        let (flat, _) = try Self.render(Self.contactScene(nil))
        let n = Shot.luma(flat.mean(near, radius: 1)), f = Shot.luma(flat.mean(far, radius: 2))
        #expect(n > f * 0.8, "ambient alone: near \(n) far \(f)")
    }

    // MARK: Colour bleeding

    static let bleedCamera = LitCamera(position: Vec3(0.75, 0.32, 0.85), target: Vec3(-0.25, 0.1, 0),
                                       fieldOfView: 40)

    /// A white wall standing on a floor, a red cube turned corner-on to it
    /// 3 cm off, under the dome alone: the wall beside the cube faces one of
    /// its red sides.
    static func bleedScene(cubeHex: String = "#C81E1E") -> LitScene {
        let white = LitMaterial(colorHex: "#E6E6E6", roughness: 0.95)
        let floor = LitMaterial(colorHex: "#BDBDBD", roughness: 0.95)
        let red = LitMaterial(colorHex: cubeHex, roughness: 0.85)
        return LitScene(camera: bleedCamera, lights: [],
                        solids: [
                            .box(size: Vec3(8, 0.1, 8), at: Vec3(0, -0.05, 0), material: floor, name: "Floor"),
                            .box(size: Vec3(0.05, 1.2, 3), at: Vec3(-0.325, 0.6, 0), material: white, name: "Wall"),
                            .box(size: Vec3(0.2, 0.2, 0.2), at: Vec3(-0.3 + 0.03 + 0.1 * 2.0.squareRoot(), 0.1, 0),
                                 rotation: Vec3(0, 45, 0), material: red, name: "Cube"),
                        ],
                        air: LitAir(density: 0, dust: 0), lens: LitLens(bloom: 0, flare: 0, exposure: 0.5),
                        environment: LitEnvironment(.overcast))
    }

    @Test func aWhiteWallBesideARedCubePicksUpItsRed() throws {
        // Beside the cube's corner nearest the wall, and far along the wall.
        let near = try #require(Self.bleedCamera.project(Vec3(-0.3, 0.1, 0.03), in: Self.size))
        let far = try #require(Self.bleedCamera.project(Vec3(-0.3, 0.1, -0.9), in: Self.size))
        // As an export carries it: three bounces.
        let q = LightTransport.Quality(samples: 48, airSteps: 8, bounces: LightTransport.Quality.export.bounces,
                                       samplesPerPass: 8)
        let (shot, _) = try Self.render(Self.bleedScene(), quality: q)
        let n = Self.hueSaturation(shot.mean(near, radius: 2)), f = Self.hueSaturation(shot.mean(far, radius: 2))
        // Toward red: a hue within a tenth of the way round of it.
        let towardRed = min(n.hue, 1 - n.hue)
        #expect(towardRed < 0.1, "hue \(n.hue)")
        #expect(n.saturation >= f.saturation + 0.08, "near \(n.saturation) far \(f.saturation)")
        // And it is the cube's colour doing it: a grey cube leaves far less
        let (grey, _) = try Self.render(Self.bleedScene(cubeHex: "#8A8A8A"), quality: q)
        // (the sky's own tint leaves the wall a little coloured there too).
        #expect(Self.hueSaturation(grey.mean(near, radius: 2)).saturation < n.saturation - 0.05)
    }

    // MARK: Reflections

    static func steelBalls(_ env: LitEnvironment?) -> LitScene {
        var scene = LitStudio.materialBalls(LitMaterial(colorHex: "#C8CACC", roughness: 0.06, metalness: 1))
        scene.environment = env
        return scene
    }

    /// The pixels of the big ball, in order of brightness.
    static func ballPixels(_ shot: Shot, scene: LitScene) throws -> [Double] {
        let centre = try #require(scene.camera.project(Vec3(-0.12, 0.07, -0.02), in: size))
        let rim = try #require(scene.camera.project(Vec3(-0.12 + 0.07, 0.07, -0.02), in: size))
        let r = Double(hypot(rim.x - centre.x, rim.y - centre.y)) * 0.85
        var out: [Double] = []
        for y in Int(Double(centre.y) - r)...Int(Double(centre.y) + r) {
            for x in Int(Double(centre.x) - r)...Int(Double(centre.x) + r) {
                let dx = Double(x) - Double(centre.x), dy = Double(y) - Double(centre.y)
                if dx * dx + dy * dy <= r * r { out.append(Shot.luma(shot.at(x, y))) }
            }
        }
        return out.sorted()
    }

    @Test func aSteelBallMirrorsTheStudiosSoftBoxes() throws {
        let plainScene = Self.steelBalls(nil), domeScene = Self.steelBalls(LitEnvironment(.studio))
        let plain = try Self.ballPixels(Self.render(plainScene).0, scene: plainScene)
        let dome = try Self.ballPixels(Self.render(domeScene).0, scene: domeScene)
        // Under one soft box the ball is mostly a dark mirror of a flat room;
        // in a studio more of it holds a bright box.
        func share(_ px: [Double]) -> Double { Double(px.filter { $0 > 0.35 }.count) / Double(max(px.count, 1)) }
        #expect(share(dome) > share(plain) * 2 + 0.03, "plain \(share(plain)) studio \(share(dome))")
        // And the room it mirrors is not black: the median pixel is lit.
        #expect(dome[dome.count / 2] > plain[plain.count / 2])
    }

    // MARK: Smoothing the grain away

    /// The noise over a flat patch of the wall: how far its pixels stray
    /// from their own neighbourhood's mean.
    static func noise(_ shot: Shot, around p: CGPoint, radius: Int = 14) -> Double {
        var diffs: [Double] = []
        let cx = Int(p.x), cy = Int(p.y)
        for y in (cy - radius)...(cy + radius) {
            for x in (cx - radius)...(cx + radius) {
                var local = 0.0
                for dy in -2...2 { for dx in -2...2 { local += Shot.luma(shot.at(x + dx, y + dy)) } }
                local /= 25
                diffs.append(Shot.luma(shot.at(x, y)) - local)
            }
        }
        let m = diffs.reduce(0, +) / Double(diffs.count)
        return (diffs.map { ($0 - m) * ($0 - m) }.reduce(0, +) / Double(diffs.count)).squareRoot()
    }

    @Test func theDomesGrainIsAtLeastHalvedAtTheSameCost() throws {
        let lt = try #require(Self.renderer)
        let scene = Self.bleedScene(cubeHex: "#8A8A8A")
        let patch = try #require(Self.bleedCamera.project(Vec3(-0.3, 0.45, -0.5), in: Self.size))
        let q = LightTransport.Quality(samples: 4, airSteps: 8, bounces: 2, samplesPerPass: 4)
        lt.smoothsBouncedLight = false
        defer { lt.smoothsBouncedLight = true }
        _ = lt.render(scene, size: Self.size, quality: q)
        // Each is timed three times, turn about, and the quickest of each is
        // compared: one frame timed while the rest of the suite holds the GPU
        // read 155 ms against 3 ms in a full run (2026-12-15) and 1 ms alone.
        var roughs: [LightTransport.Frame] = [], smooths: [LightTransport.Frame] = []
        for _ in 0..<3 {
            lt.smoothsBouncedLight = false
            roughs.append(try #require(lt.render(scene, size: Self.size, quality: q)))
            lt.smoothsBouncedLight = true
            smooths.append(try #require(lt.render(scene, size: Self.size, quality: q)))
        }
        let rough = roughs[0], smooth = smooths[0]
        let a = Self.noise(Shot(rough.image), around: patch), b = Self.noise(Shot(smooth.image), around: patch)
        #expect(b <= a * 0.5, "grain \(a) -> \(b)")
        // The smoothing is a few passes over the picture: the same cost
        // within a fifth (or 4 ms, for a frame this small).
        let roughMS = roughs.map(\.gpuMS).min() ?? 0, smoothMS = smooths.map(\.gpuMS).min() ?? 0
        #expect(smoothMS <= roughMS * 1.2 + 4, "\(roughMS) ms -> \(smoothMS) ms")
    }

    @Test func exportsCarryThreeBounces() {
        #expect(LightTransport.Quality.export.bounces >= 3)
        #expect(LightTransport.Quality.still.bounces >= 3)
    }

    // MARK: The person's own picture

    /// A small EXR of a sky: bright overhead, dark below.
    static func writeSky(to url: URL) throws {
        let w = 64, h = 32
        var floats = [Float](repeating: 0, count: w * h * 4)
        for y in 0..<h {
            for x in 0..<w {
                let k = (y * w + x) * 4
                let v: Float = y < h / 2 ? 2.5 : 0.05
                floats[k] = v * 0.9; floats[k + 1] = v * 0.95; floats[k + 2] = v; floats[k + 3] = 1
            }
        }
        let space = try #require(CGColorSpace(name: CGColorSpace.extendedLinearSRGB))
        let data = floats.withUnsafeBytes { Data($0) }
        let provider = try #require(CGDataProvider(data: data as CFData))
        let image = try #require(CGImage(width: w, height: h, bitsPerComponent: 32, bitsPerPixel: 128,
                                         bytesPerRow: w * 16, space: space,
                                         bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue
                                             | CGBitmapInfo.floatComponents.rawValue
                                             | CGBitmapInfo.byteOrder32Little.rawValue),
                                         provider: provider, decode: nil, shouldInterpolate: false,
                                         intent: .defaultIntent))
        let dest = try #require(CGImageDestinationCreateWithURL(url as CFURL, "com.ilm.openexr-image" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, image, nil)
        #expect(CGImageDestinationFinalize(dest))
    }

    @Test func aPersonsOwnEXRLightsTheScene() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("photonz-env-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("sky.exr")
        try Self.writeSky(to: url)
        let map = try #require(EnvironmentMap(picture: url, env: LitEnvironment(.picture, picturePath: url.path),
                                              width: 128, height: 64))
        // Read at its full range: brighter than white overhead.
        #expect(map.radiance(toward: Vec3(0, 1, 0)).x > 1.5)
        #expect(map.radiance(toward: Vec3(0, -1, 0)).x < 0.2)

        let (far, _) = try (Self.contactPlaces().far, ())
        var lit = Self.contactScene(LitEnvironment(.picture, picturePath: url.path))
        lit.ambient = 0
        let (shot, _) = try Self.render(lit)
        #expect(Shot.luma(shot.mean(far, radius: 2)) > 0.1)
        // A file that is not there lights nothing and draws as before.
        var missing = lit
        missing.environment = LitEnvironment(.picture, picturePath: dir.appendingPathComponent("gone.exr").path)
        let (dark, _) = try Self.render(missing)
        #expect(Shot.luma(dark.mean(far, radius: 2)) < 0.02)
    }

    // MARK: The map's tables

    @Test func theTablesAimSamplesWhereTheLightIs() throws {
        let map = try #require(EnvironmentMap(procedural: LitEnvironment(.sunset), width: 256, height: 128))
        #expect(abs((map.probability.reduce(0, +)) - 1) < 1e-3)
        #expect(map.rows.last == 1)
        // The texel holding the sun is the likeliest of all.
        let sunAt = map.probability.indices.max { map.probability[$0] < map.probability[$1] } ?? 0
        let (u, v) = (Double(sunAt % 256) / 256, Double(sunAt / 256) / 128)
        let d = LitEnvironment.direction(u: u, v: v)
        #expect(d.y > -0.05 && d.y < 0.15, "\(d)")
    }
}
