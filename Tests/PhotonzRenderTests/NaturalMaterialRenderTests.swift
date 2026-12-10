import CoreGraphics
import simd
import Foundation
import Testing
import PhotonzCore
@testable import PhotonzRender

/// What each layer of a real material does to a picture, measured on the
/// material balls (`LitStudio.materialBalls`): two spheres and a rounded
/// cube on a studio sweep under one soft box. Every place read is worked out
/// in 3D and projected with the scene's camera
/// (`natural-materials-glass-metal-plastic-wood-velve`).
@Suite("Natural materials, rendered", .serialized)
struct NaturalMaterialRenderTests {

    static let size = CGSize(width: 480, height: 320)
    static let quality = LightTransport.Quality(samples: 12, airSteps: 16, bounces: 2, samplesPerPass: 6)
    nonisolated(unsafe) static let renderer = LightTransport()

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
            rgb = (0..<(width * height)).map { i in SIMD3(lin(bytes[i * 4]), lin(bytes[i * 4 + 1]), lin(bytes[i * 4 + 2])) }
        }

        func at(_ x: Int, _ y: Int) -> SIMD3<Float> { rgb[min(max(y, 0), height - 1) * width + min(max(x, 0), width - 1)] }
        static func luma(_ c: SIMD3<Float>) -> Double { Double(0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z) }

        /// Mean colour in a square of `radius` pixels round `p`.
        func mean(_ p: CGPoint, radius: Int = 2) -> SIMD3<Float> {
            var total = SIMD3<Float>(repeating: 0), n: Float = 0
            let cx = Int(p.x.rounded()), cy = Int(p.y.rounded())
            for y in (cy - radius)...(cy + radius) {
                for x in (cx - radius)...(cx + radius) { total += at(x, y); n += 1 }
            }
            return total / n
        }

        /// Every pixel inside a disc.
        func disc(_ centre: CGPoint, _ r: Double) -> [(x: Double, y: Double, c: SIMD3<Float>)] {
            var out: [(Double, Double, SIMD3<Float>)] = []
            for y in Int(centre.y - r)...Int(centre.y + r) {
                for x in Int(centre.x - r)...Int(centre.x + r) {
                    let dx = Double(x) - centre.x, dy = Double(y) - centre.y
                    if dx * dx + dy * dy <= r * r { out.append((Double(x), Double(y), at(x, y))) }
                }
            }
            return out
        }
    }

    static func shot(_ material: LitMaterial) throws -> Shot {
        let lt = try #require(renderer)
        let frame = try #require(lt.render(LitStudio.materialBalls(material), size: size, quality: quality))
        return Shot(frame.image)
    }

    static func shot(_ material: NaturalMaterial) throws -> Shot { try shot(material.material(tintHex: nil)) }

    static func plain(_ material: NaturalMaterial) -> LitMaterial {
        var m = material.material(tintHex: nil)
        m.surface = nil
        return m
    }

    static var camera: LitCamera { LitStudio.materialBalls(LitMaterial(colorHex: "#FFFFFF")).camera }

    static func onScreen(_ p: Vec3) throws -> CGPoint {
        let at = try #require(camera.project(p, in: size))
        try #require(at.x >= 4 && at.y >= 4 && at.x < size.width - 4 && at.y < size.height - 4)
        return at
    }

    /// The big ball: its middle on screen and its radius in pixels.
    static func ball() throws -> (CGPoint, Double) {
        let centre = Vec3(-0.12, 0.07, -0.02)
        let c = try onScreen(centre)
        let side = try onScreen(centre + Vec3(0.07, 0, 0))
        return (c, Double(abs(side.x - c.x)))
    }

    /// A point on the big ball's front, `angle` degrees round from straight
    /// at the camera toward screen direction (dx, dy), `share` of the way out.
    static func onBall(_ share: Double, toward dx: Double, _ dy: Double) throws -> CGPoint {
        let (c, r) = try ball()
        let l = (dx * dx + dy * dy).squareRoot()
        return CGPoint(x: c.x + dx / l * r * share, y: c.y + dy / l * r * share)
    }

    // MARK: Metals take their colour from n and k

    @Test func goldIsYellowAndSteelIsNeutral() throws {
        let (c, r) = try Self.ball()
        func mean(_ shot: Shot) -> SIMD3<Float> {
            let px = shot.disc(c, r * 0.9)
            return px.reduce(SIMD3<Float>(repeating: 0)) { $0 + $1.c } / Float(px.count)
        }
        let gold = mean(try Self.shot(.gold))
        #expect(gold.x > gold.y && gold.y > gold.z)
        #expect(gold.z / gold.x < 0.55, "gold's blue \(gold.z) against its red \(gold.x)")
        let copper = mean(try Self.shot(.copper))
        #expect(copper.y / copper.x < gold.y / gold.x, "copper is redder than gold")
        // Steel mirrors the warm studio round it as it is: its colour leans
        // no further than the floor's does.
        let steelShot = try Self.shot(.polishedSteel)
        let steel = mean(steelShot)
        let floor = steelShot.mean(try Self.onScreen(Vec3(-0.05, 0, 0.2)), radius: 4)
        #expect(steel.z / steel.x > floor.z / floor.x * 0.9,
                "steel's blue to red \(steel.z / steel.x), the floor's \(floor.z / floor.x)")
    }

    // MARK: Brushed metal draws its highlight out across its grooves

    @Test func brushedMetalStretchesItsHighlightAcrossItsGrooves() throws {
        let (c, r) = try Self.ball()
        // How tall the highlight is against how wide: the second moments of
        // the brightest part of the ball.
        func aspect(_ shot: Shot) -> Double {
            let px = shot.disc(c, r * 0.95)
            let top = px.map { Shot.luma($0.c) }.max() ?? 0
            let bright = px.filter { Shot.luma($0.c) > top * 0.6 }
            let n = Double(bright.count)
            let mx = bright.reduce(0) { $0 + $1.x } / n, my = bright.reduce(0) { $0 + $1.y } / n
            let vx = bright.reduce(0) { $0 + ($1.x - mx) * ($1.x - mx) } / n
            let vy = bright.reduce(0) { $0 + ($1.y - my) * ($1.y - my) } / n
            return (vy / max(vx, 1e-6)).squareRoot()
        }
        var round = NaturalMaterial.brushedAluminum.material(tintHex: nil)
        round.surface?.anisotropy = 0
        round.surface?.detail = .none
        let brushed = aspect(try Self.shot(.brushedAluminum))
        let even = aspect(try Self.shot(round))
        #expect(brushed > even * 1.3, "brushed \(brushed), round \(even)")
    }

    // MARK: Cloth glows at its edges

    @Test func velvetGlowsAtItsEdges() throws {
        // The ball's outer ring against its middle.
        func edgeToMiddle(_ shot: Shot) throws -> Double {
            let (c, r) = try Self.ball()
            func ring(_ from: Double, _ to: Double) -> Double {
                let px = shot.disc(c, r * to).filter {
                    let d = (($0.x - c.x) * ($0.x - c.x) + ($0.y - c.y) * ($0.y - c.y)).squareRoot()
                    return d >= r * from
                }
                return px.reduce(0) { $0 + Shot.luma($1.c) } / Double(max(px.count, 1))
            }
            return ring(0.82, 0.96) / max(ring(0, 0.5), 1e-6)
        }
        let velvet = try edgeToMiddle(try Self.shot(.velvet))
        let plain = try edgeToMiddle(try Self.shot(Self.plain(.velvet)))
        #expect(velvet > plain * 1.3, "velvet's edge to middle \(velvet), plain \(plain)")
    }

    // MARK: Light goes under a soft surface and comes out past its shadow line

    @Test func lightWrapsPastTheShadowLineOfPlastic() throws {
        // Low on the ball's right, turned from the soft box: lit only by
        // what bounces, unless light under the surface carries some round.
        let p = try Self.onBall(0.75, toward: 1, 0.35)
        let soft = Shot.luma(try Self.shot(.glossyPlastic).mean(p))
        let plain = Shot.luma(try Self.shot(Self.plain(.glossyPlastic)).mean(p))
        #expect(soft > plain * 1.15, "with light under the surface \(soft), without \(plain)")
    }

    // MARK: Wood shows its rings

    @Test func woodShowsItsRings() throws {
        // Down the cube's front face: its rings run along the grain (the
        // solid's x), so down the face they come one after another; plain
        // varies only with the light.
        let cube = LitSolid.box(size: Vec3(0.1, 0.1, 0.1), at: Vec3(0.11, 0.05, -0.06), rotation: Vec3(0, 32, 0))
        let (r0, r1, r2) = cube.rotationRows
        func world(_ l: Vec3) -> Vec3 { cube.position + Vec3(r0.dot(l), r1.dot(l), r2.dot(l)) }
        func spread(_ shot: Shot) throws -> Double {
            let values = try stride(from: -0.035, through: 0.035, by: 0.0025).map { x in
                Shot.luma(shot.mean(try Self.onScreen(world(Vec3(0, x, 0.05))), radius: 1))
            }
            // How much each step differs from the next, against the mean:
            // rings and fibres change in a few millimetres, the light across
            // a face does not.
            let m = values.reduce(0, +) / Double(values.count)
            let steps = zip(values, values.dropFirst()).map { abs($0 - $1) }
            return steps.reduce(0, +) / Double(steps.count) / max(m, 1e-6)
        }
        let wood = try spread(try Self.shot(.rawWood))
        let plain = try spread(try Self.shot(Self.plain(.rawWood)))
        #expect(wood > 0.06, "wood's spread \(wood)")
        #expect(wood > plain * 3, "wood \(wood), plain \(plain)")
    }

    // MARK: A rounded edge sits in the light like its faces

    @Test func aSmallRoundedEdgeIsNotInItsOwnShadow() throws {
        // A plain pale cube: its rounded edge between the two faces the
        // camera sees is lit somewhere between them, never darker than both.
        let shot = try Self.shot(LitMaterial(colorHex: "#EEEBE4", roughness: 0.9))
        let cube = LitSolid.box(size: Vec3(0.1, 0.1, 0.1), at: Vec3(0.11, 0.05, -0.06), rotation: Vec3(0, 32, 0))
        let (r0, r1, r2) = cube.rotationRows
        func world(_ l: Vec3) -> Vec3 { cube.position + Vec3(r0.dot(l), r1.dot(l), r2.dot(l)) }
        let h = 0.05, r = 0.012, k = (h - r) + r * 0.7071
        let edge = Shot.luma(shot.mean(try Self.onScreen(world(Vec3(-k, 0, k))), radius: 0))
        let front = Shot.luma(shot.mean(try Self.onScreen(world(Vec3(-0.02, 0, h)))))
        let side = Shot.luma(shot.mean(try Self.onScreen(world(Vec3(-h, 0, 0.02)))))
        #expect(edge > min(front, side) * 0.9, "edge \(edge), faces \(front) and \(side)")
    }

    // MARK: The swatches a person picks from

    @Test func everyMaterialHasASwatchWithItsBallOnIt() throws {
        let swatches = MaterialSwatch.render(pixels: 48)
        #expect(swatches.count == NaturalMaterial.allCases.count)
        for (material, image) in swatches {
            #expect(image.width == 48 && image.height == 48)
            let shot = Shot(image)
            // The ball differs from the backdrop round it.
            let ball = shot.mean(CGPoint(x: 20, y: 22), radius: 4)
            let corner = shot.mean(CGPoint(x: 3, y: 3), radius: 2)
            #expect(simd_length(ball - corner) > 0.01, "\(material)'s ball does not show")
        }
        let gold = Shot(try #require(swatches[.gold])).mean(CGPoint(x: 22, y: 24), radius: 6)
        #expect(gold.x > gold.z * 1.8, "gold's swatch is yellow")
        if let folder = ProcessInfo.processInfo.environment["PHOTONZ_LIGHT_DUMP"] {
            for (material, image) in swatches {
                LightTransportDumpTests.write(image, "swatches/\(material.rawValue).png")
            }
            _ = folder
        }
    }

    // MARK: Every material draws

    @Test func everyMaterialDrawsOnTheBall() throws {
        let (c, r) = try Self.ball()
        for material in NaturalMaterial.allCases {
            let shot = try Self.shot(material)
            let px = shot.disc(c, r * 0.8)
            let mean = px.reduce(0) { $0 + Shot.luma($1.c) } / Double(px.count)
            #expect(mean.isFinite && mean > 0.004, "\(material) reads \(mean)")
        }
    }

    // MARK: Nothing real is flawless

    /// The haze a smudged mirror smears round its highlight: the mean
    /// luminance in a band 2 to 10 pixels outside where a clean ball
    /// (`clean`) mirrors the soft box. A clean mirror's highlight has a
    /// hard edge; a fingered one glows out past it.
    static func halo(_ shot: Shot, over clean: Shot) throws -> Double {
        let (c, r) = try ball()
        let px = clean.disc(c, r * 0.9)
        let top = px.map { Shot.luma($0.c) }.max() ?? 0
        let spot = px.filter { Shot.luma($0.c) > top * 0.6 }
        let inSpot = Set(spot.map { Int($0.y) * 10_000 + Int($0.x) })
        let xs = spot.map { Int($0.x) }, ys = spot.map { Int($0.y) }
        guard let x0 = xs.min(), let x1 = xs.max(), let y0 = ys.min(), let y1 = ys.max() else { return 0 }
        var total = 0.0, n = 0.0
        for y in (y0 - 10)...(y1 + 10) {
            for x in (x0 - 10)...(x1 + 10) where !inSpot.contains(y * 10_000 + x) {
                var nearest = Int.max
                for dy in -10...10 { for dx in -10...10 where inSpot.contains((y + dy) * 10_000 + x + dx) {
                    nearest = min(nearest, dx * dx + dy * dy)
                } }
                guard nearest >= 4 && nearest <= 100 else { continue }
                total += Shot.luma(shot.at(x, y))
                n += 1
            }
        }
        return total / max(n, 1)
    }

    @Test func aWornMirrorShowsSmudgesInItsHighlightAndAnUnwornOneDoesNot() throws {
        var unworn = NaturalMaterial.polishedSteel.material(tintHex: nil)
        unworn.surface?.wear = 0
        let cleanShot = try Self.shot(unworn)
        let worn = try Self.halo(try Self.shot(.polishedSteel), over: cleanShot)
        let clean = try Self.halo(cleanShot, over: cleanShot)
        print("[materials] polished steel halo round its highlight: worn \(worn), unworn \(clean)")
        #expect(worn > clean * 1.15, "worn \(worn) against unworn \(clean)")
    }
}
