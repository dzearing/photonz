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
        // How tall the soft box's highlight is against how wide: the second
        // moments of the brightest part of the ball's left half, where it
        // lies. The window's own on the right would be counted as width.
        func aspect(_ shot: Shot) -> Double {
            let px = shot.disc(c, r * 0.95).filter { $0.x < c.x + r * 0.2 }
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
        #expect(brushed > even * 1.5, "brushed \(brushed), round \(even)")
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
        // One sun straight from the right and nothing else, so the ball's
        // middle is its shadow line. A twentieth of the way past it only light
        // carried under the surface shows. The same plastic with that turned
        // off is what it is held against: the material balls' soft box hid
        // the shadow line, and the shade blotches a plain colour used to get
        // (until 2026-12-21) were what passed.
        let lt = try #require(Self.renderer)
        func past(_ carried: Double?) throws -> Double {
            var m = NaturalMaterial.glossyPlastic.material(tintHex: nil)
            if let carried { m.surface?.subsurface = carried }
            var s = LitStudio.materialBalls(m)
            s.lights = [.sun(from: Vec3(1, 0, 0), intensity: 10)]
            s.environment = nil
            s.ambient = 0
            s.backgroundIntensity = 0
            s.lens = LitLens(bloom: 0, flare: 0)
            // One bounce: what the floor sends back is not the question.
            var q = Self.quality
            q.bounces = 0
            let shot = Shot(try #require(lt.render(s, size: Self.size, quality: q)).image)
            let p = try Self.onScreen(Vec3(-0.12 - 0.0035, 0.07, -0.02) + Vec3(0, 0, 0.0696))
            return Shot.luma(shot.mean(p, radius: 1))
        }
        let soft = try past(nil), without = try past(0)
        print("light past the shadow line: \(soft), \(without) with none carried")
        #expect(soft > 0.001, "nothing past the shadow line: \(soft)")
        #expect(soft > without * 3, "with light under the surface \(soft), without \(without)")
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

    // MARK: A finished still is not grainy

    /// How grainy the big ball is: each pixel's luma against the mean of its
    /// eight neighbours, averaged over the ball, against its mean luma. The
    /// light across a ball changes over many pixels; grain changes at one.
    /// Fine wear and scratches change at one too, so even a clean picture
    /// keeps some: four times the samples halves the noise, and the measure
    /// comes down by about a third (2026-12-09: glass 0.048 to 0.027, gold
    /// 0.045 to 0.029, frosted glass 0.069 to 0.042).
    static func grain(_ shot: Shot) throws -> Double {
        let (c, r) = try ball()
        var total = 0.0, light = 0.0, n = 0.0
        for p in shot.disc(c, r * 0.85) {
            let x = Int(p.x), y = Int(p.y)
            var around = 0.0
            for dy in -1...1 { for dx in -1...1 where dx != 0 || dy != 0 { around += Shot.luma(shot.at(x + dx, y + dy)) } }
            total += abs(Shot.luma(p.c) - around / 8)
            light += Shot.luma(p.c)
            n += 1
        }
        return total / max(light, 1e-6) * (n > 0 ? 1 : 0)
    }

    /// Since the light kept sharp is smoothed where its samples disagree
    /// (`sharpAtrous`, 2026-12-17), a video frame is cleaner than a still
    /// was before it (glass 0.016 against 0.027, gold 0.021 against 0.029,
    /// frosted glass 0.039 against 0.042), and the still, traced four times
    /// harder, is cleaner still: what is left in both is mostly the wear.
    static let stillGrainBefore: [NaturalMaterial: Double] = [.clearGlass: 0.027, .gold: 0.029, .frostedGlass: 0.042]

    @Test func aStillPictureOfGlassAndGoldIsNotGrainyAndNeitherIsAVideoFrame() throws {
        let lt = try #require(Self.renderer)
        for material in [NaturalMaterial.clearGlass, .gold, .frostedGlass] {
            let scene = LitStudio.materialBalls(material.material(tintHex: nil))
            let video = try #require(lt.render(scene, size: Self.size, quality: .export))
            let still = try #require(lt.render(scene, size: Self.size, quality: .still))
            let v = try Self.grain(Shot(video.image)), s = try Self.grain(Shot(still.image))
            print("[materials] \(material.rawValue) grain: video frame \(v), still \(s)")
            let before = try #require(Self.stillGrainBefore[material])
            #expect(v < before, "\(material.rawValue): video \(v) against a still's \(before) before")
            #expect(s <= v * 1.02, "\(material.rawValue): still \(s) against video \(v)")
        }
    }

    @Test func aStillIsTracedHarderThanAVideoFrame() {
        let still = DocumentRenderer.realLightQuality(finished: true, moving: false, still: true)
        let video = DocumentRenderer.realLightQuality(finished: true, moving: false, still: false)
        #expect(video == .export)
        #expect(still == .still)
        #expect(still.samples >= video.samples * 4)
        #expect(still.bounces >= video.bounces)
    }

    // MARK: Nothing woven or grown is even

    /// How uneven a surface is at the size of a fingertip rather than a
    /// thread: the big ball cut into blocks of `block` pixels, each block's
    /// mean luma against the same block on the same ball without its
    /// detail (so the light across the ball cancels), the spread of those
    /// ratios. A crushed pile, a slubbed weave and a board's streaks vary
    /// block to block; one even texture averages away inside a block.
    static func unevenness(_ shot: Shot, against plain: Shot, block: Int = 6) throws -> Double {
        let (c, r) = try ball()
        var ratios: [Double] = []
        let lo = Int(c.x - r * 0.7), hi = Int(c.x + r * 0.7)
        for by in stride(from: Int(c.y - r * 0.7), to: Int(c.y + r * 0.7), by: block) {
            for bx in stride(from: lo, to: hi, by: block) {
                let dx = Double(bx + block / 2) - c.x, dy = Double(by + block / 2) - c.y
                guard dx * dx + dy * dy < r * r * 0.49 else { continue }
                var a = 0.0, b = 0.0
                for y in by..<(by + block) { for x in bx..<(bx + block) {
                    a += Shot.luma(shot.at(x, y)); b += Shot.luma(plain.at(x, y))
                } }
                if b > 1e-4 { ratios.append(log(max(a, 1e-6) / b)) }
            }
        }
        let m = ratios.reduce(0, +) / Double(max(ratios.count, 1))
        return (ratios.map { ($0 - m) * ($0 - m) }.reduce(0, +) / Double(max(ratios.count, 1))).squareRoot()
    }

    @Test func velvetAndFabricAreUnevenAtTheSizeOfAFingertip() throws {
        // Before the patches (2026-12-09) both read 0: their pile and threads
        // were far below a pixel here and faded out, leaving one even colour.
        for (material, bar) in [(NaturalMaterial.velvet, 0.06), (.fabric, 0.03)] {
            // The same material with its detail off: its sheen and wear stay.
            var even = material.material(tintHex: nil)
            even.surface?.detailStrength = 0
            let shot = try Self.shot(material), plain = try Self.shot(even)
            let u = try Self.unevenness(shot, against: plain)
            print("[materials] \(material.rawValue) unevenness \(u)")
            #expect(u > bar, "\(material.rawValue): \(u)")
        }
    }

    /// How alike a board's rings are: down the cube's front face, the depth
    /// of each dark ring below the light either side of it, and the spread
    /// of those depths against their mean. Real growth rings come strong
    /// and faint and wide and narrow; a regular pattern's are all one depth.
    @Test func woodRingsAreNotAllAlike() throws {
        let cube = LitSolid.box(size: Vec3(0.1, 0.1, 0.1), at: Vec3(0.11, 0.05, -0.06), rotation: Vec3(0, 32, 0))
        let (r0, r1, r2) = cube.rotationRows
        func world(_ l: Vec3) -> Vec3 { cube.position + Vec3(r0.dot(l), r1.dot(l), r2.dot(l)) }
        let lt = try #require(Self.renderer)
        let big = CGSize(width: 960, height: 640)
        let frame = try #require(lt.render(LitStudio.materialBalls(NaturalMaterial.rawWood.material(tintHex: nil)),
                                           size: big, quality: Self.quality))
        let shot = Shot(frame.image)
        let cam = Self.camera
        var values: [Double] = []
        for x in stride(from: -0.042, through: 0.042, by: 0.0003) {
            for z in [-0.02, 0.0, 0.02] {
                let p = try #require(cam.project(world(Vec3(z, x, 0.05)), in: big))
                values.append(Shot.luma(shot.mean(p, radius: 0)))
            }
        }
        // Three columns side by side, averaged.
        var line: [Double] = []
        for i in stride(from: 0, to: values.count - 2, by: 3) {
            let sum: Double = values[i] + values[i + 1] + values[i + 2]
            line.append(sum / 3)
        }
        var depths: [Double] = []
        // A ring is the darkest point within half a ring (1.8 mm) either
        // side, measured against the lightest in that span.
        let span = 6
        for i in span..<(line.count - span) {
            let window = line[(i - span)...(i + span)]
            guard line[i] == window.min() else { continue }
            let around = window.max() ?? line[i]
            let d = (around - line[i]) / max(around, 1e-6)
            if d > 0.04 { depths.append(d) }
        }
        let m = depths.reduce(0, +) / Double(max(depths.count, 1))
        let sd = (depths.map { ($0 - m) * ($0 - m) }.reduce(0, +) / Double(max(depths.count, 1))).squareRoot()
        print("[materials] raw wood: \(depths.count) rings, depth \(m), spread \(sd / max(m, 1e-6))")
        #expect(depths.count >= 6)
        // Every ring one depth (2026-12-09) spread 0.195; each its own, 0.28.
        #expect(sd / max(m, 1e-6) > 0.25, "rings' depths spread \(sd / max(m, 1e-6))")
    }

    // MARK: Outlines

    /// Every solid's outline in a finished picture is as soft as the light
    /// that makes it: the smoothing of the bounced light kept each edge
    /// pixel's own share of each surface. Until 2026-12-10 it was guided by
    /// ONE sample's surface, so an edge pixel took on its neighbours' light
    /// wholesale and every ball's outline came out in stair steps (the blind
    /// judge's "jagged edges"). Measured on the edges of the balls in the
    /// studio room, against the same picture traced at four times the
    /// samples with no smoothing at all: the smoothed edges may stray from
    /// it by little more than the unsmoothed ones do.
    @Test func outlinesKeepTheirSoftnessUnderTheSmoothing() throws {
        let lt = try #require(Self.renderer)
        defer { lt.smoothsBouncedLight = true }
        var scene = LitStudio.materialBalls(NaturalMaterial.polishedSteel.material(tintHex: nil))
        scene.environment = LitEnvironment(.studio)
        let q = LightTransport.Quality(samples: 48, airSteps: 16, bounces: 2, samplesPerPass: 8)
        let truthQ = LightTransport.Quality(samples: 192, airSteps: 16, bounces: 2, samplesPerPass: 8)
        lt.smoothsBouncedLight = false
        let truthFrame = try #require(lt.render(scene, size: Self.size, quality: truthQ, depths: true))
        let truth = Shot(truthFrame.image)
        let depth = try #require(truthFrame.depth)
        let rough = Shot(try #require(lt.render(scene, size: Self.size, quality: q)).image)
        lt.smoothsBouncedLight = true
        let smooth = Shot(try #require(lt.render(scene, size: Self.size, quality: q)).image)
        // The outlines: pixels beside a jump in depth of more than 5 percent
        // (a ball against the floor or the wall behind it), and their
        // neighbours; never a shadow's edge or a reflection's.
        let w = truth.width
        var onEdge = [Bool](repeating: false, count: w * truth.height)
        for y in 1..<(truth.height - 1) {
            for x in 1..<(w - 1) {
                let z = depth[y * w + x]
                let jump = [depth[y * w + x + 1], depth[(y + 1) * w + x]].contains { abs($0 - z) > 0.05 * min($0, z) }
                if jump { for dy in -1...1 { for dx in -1...1 { onEdge[(y + dy) * w + x + dx] = true } } }
            }
        }
        var band: [(Int, Int)] = []
        for y in 2..<(truth.height - 2) { for x in 2..<(w - 2) where onEdge[y * w + x] { band.append((x, y)) } }
        func strays(_ shot: Shot) -> Double {
            band.map { abs(Shot.luma(shot.at($0.0, $0.1)) - Shot.luma(truth.at($0.0, $0.1))) }
                .reduce(0, +) / Double(max(band.count, 1))
        }
        let r = strays(rough), s = strays(smooth)
        print("[materials] outlines: \(band.count) edge pixels, unsmoothed strays \(r), smoothed \(s)")
        #expect(band.count > 200)
        #expect(s <= r * 1.1, "smoothed edges stray \(s) from the reference, unsmoothed \(r)")
    }
}
