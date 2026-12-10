import CoreGraphics
import Foundation
import ImageIO
import simd
import Testing
import PhotonzCore
@testable import PhotonzRender

// MARK: The fibre scenes

extension LitStudio {
    /// A soft ball, a cushion and a word on a dark studio floor, the way soft
    /// things are photographed: a key light up front on the left and a back
    /// light behind and above them, aimed at the camera, so a furry edge
    /// shows whether it glows. Real sizes: a 24 cm ball, a 26 cm cushion, a
    /// word 11 cm tall.
    static func fibreTrio(ball: LitMaterial, cushion: LitMaterial, word: LitMaterial,
                          turn: Double = 0) -> LitScene {
        let floor = LitMaterial(colorHex: "#2C2B2A", roughness: 0.85)
        let r = 0.12
        return LitScene(
            camera: LitCamera(position: Vec3(0, 0.25, 1.2), target: Vec3(0, 0.1, 0), fieldOfView: 32),
            lights: [.area(at: Vec3(-0.9, 0.8, 1.0), aimedAt: Vec3(0, 0.1, 0), size: 0.6, colorHex: "#FFF4E8",
                           intensity: 2.2),
                     .area(at: Vec3(0.1, 1.3, -1.0), aimedAt: Vec3(0, 0.12, 0), size: 0.8, colorHex: "#EAF2FF",
                           intensity: 6)],
            solids: [
                .box(size: Vec3(8, 0.1, 8), at: Vec3(0, -0.05, 0), material: floor, name: "Floor"),
                .box(size: Vec3(r * 2, r * 2, r * 2), at: Vec3(-0.36, r, 0), bevel: r, rotation: Vec3(0, turn, 0),
                     material: ball, name: "Ball"),
                .box(size: Vec3(0.26, 0.09, 0.22), at: Vec3(0.02, 0.045, 0.05), bevel: 0.04,
                     rotation: Vec3(0, -18 + turn, 0), material: cushion, name: "Cushion"),
                .extrudedText("felt", fontName: "Helvetica-Bold", height: 0.11, depth: 0.025, bevel: 0.002,
                              at: Vec3(0.37, 0.07, 0), rotation: Vec3(0, -12 + turn, 0), material: word, name: "Word"),
            ],
            air: LitAir(density: 0, dust: 0), lens: LitLens(bloom: 0.05, flare: 0, exposure: 0),
            backgroundHex: "#1A1A1C", backgroundIntensity: 1, ambient: 0.03)
    }

    /// How strong the rim ball's back light is: set so a plain matte ball's
    /// rim stays darker than its middle (measured 2026-12-09).
    static let rimBackLight = 1.6

    /// One ball against the dark, lit from the front by a soft key and from
    /// behind and above by a soft box out of the picture: its rim can be
    /// read against its middle. Radius 12 cm.
    static func rimBall(_ material: LitMaterial) -> LitScene {
        let r = 0.12
        return LitScene(
            camera: LitCamera(position: Vec3(0, r, 1.2), target: Vec3(0, r, 0), fieldOfView: 22),
            lights: [.area(at: Vec3(-0.5, 0.6, 1.1), aimedAt: Vec3(0, r, 0), size: 0.5, colorHex: "#FFF4E8",
                           intensity: 1.6),
                     .area(at: Vec3(0, 0.95, -0.85), aimedAt: Vec3(0, r, 0), size: 0.4, colorHex: "#EAF2FF",
                           intensity: Self.rimBackLight)],
            solids: [.box(size: Vec3(r * 2, r * 2, r * 2), at: Vec3(0, r, 0), bevel: r, material: material,
                          name: "Ball")],
            air: LitAir(density: 0, dust: 0), lens: LitLens(bloom: 0, flare: 0, exposure: 0),
            backgroundHex: "#000000", backgroundIntensity: 0, ambient: 0.02)
    }
}

/// Fur, plush and felt under a real light (`LitFibre`), measured
/// (`fur-plush-and-felt-soft-surfaces-with-real-fibre`).
@Suite("Fibres, rendered", .serialized)
struct FibreRenderTests {
    nonisolated(unsafe) static let renderer = LightTransport()
    typealias Shot = NaturalMaterialRenderTests.Shot

    static let rimSize = CGSize(width: 480, height: 480)

    /// What the rim ball shows of a material: its front-lit middle's mean
    /// brightness, its back-lit rim's (the brightest tenth of a band round
    /// its upper edge on the side away from the key light, where only the
    /// light from behind reaches), and how long its outline is.
    struct Rim {
        let centre: Double, rim: Double, outline: Int
        var ratio: Double { rim / max(centre, 1e-9) }
    }

    static func rim(_ shot: Shot) throws -> Rim {
        let scene = LitStudio.rimBall(LitMaterial(colorHex: "#FFFFFF"))
        let r = 0.12
        let c = try #require(scene.camera.project(Vec3(0, r, 0), in: rimSize))
        let e = try #require(scene.camera.project(Vec3(r, r, 0), in: rimSize))
        let R = Double(abs(e.x - c.x))
        var centre = 0.0, n = 0.0
        var band: [Double] = []
        for y in 0..<shot.height {
            for x in 0..<shot.width {
                let dx = Double(x) - c.x, dy = Double(y) - c.y
                let d = (dx * dx + dy * dy).squareRoot()
                let l = Shot.luma(shot.at(x, y))
                if d < 0.3 * R { centre += l; n += 1 }
                if d > 0.9 * R && d < 1.12 * R && dx > 0 && dy < 0 { band.append(l) }
            }
        }
        centre /= max(n, 1)
        band.sort()
        let rim = band.isEmpty ? 0 : band[Int(Double(band.count - 1) * 0.9)]
        return Rim(centre: centre, rim: rim, outline: 0)
    }

    /// How long a ball's outline is: drawn black against white with no
    /// light, each pixel is as dark as the ball covers it, and the outline
    /// runs where it is half covered, counted pixel edge by pixel edge.
    static func outline(_ material: NaturalMaterial?, quality: LightTransport.Quality) throws -> Int {
        let lt = try #require(renderer)
        var scene = LitStudio.rimBall(material?.material(tintHex: "#000000") ?? LitMaterial(colorHex: "#000000",
                                                                                            roughness: 1))
        scene.lights = []
        scene.ambient = 0
        scene.backgroundHex = "#FFFFFF"
        scene.backgroundIntensity = 1
        let frame = try #require(lt.render(scene, size: rimSize, quality: quality))
        if let folder = ProcessInfo.processInfo.environment["PHOTONZ_FIBRE_DUMP"] {
            write(frame.image, folder + "/outline-\(material?.rawValue ?? "smooth").png")
        }
        let shot = Shot(frame.image)
        // Half way between the bare white (a corner) and the covered black,
        // through the film curve the picture is finished with.
        let white = Shot.luma(shot.at(2, 2))
        func clear(_ x: Int, _ y: Int) -> Bool { Shot.luma(shot.at(x, y)) > white * 0.5 }
        var outline = 0
        for y in 0..<shot.height {
            for x in 0..<shot.width {
                let c = clear(x, y)
                if x + 1 < shot.width, c != clear(x + 1, y) { outline += 1 }
                if y + 1 < shot.height, c != clear(x, y + 1) { outline += 1 }
            }
        }
        return outline
    }

    static func rimShot(_ material: LitMaterial, quality: LightTransport.Quality) throws -> Shot {
        let lt = try #require(renderer)
        let frame = try #require(lt.render(LitStudio.rimBall(material), size: rimSize, quality: quality))
        return Shot(frame.image)
    }

    static func write(_ image: CGImage, _ path: String) {
        let url = URL(fileURLWithPath: path) as CFURL
        guard let dest = CGImageDestinationCreateWithURL(url, "public.png" as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationFinalize(dest)
    }

    static let measured = LightTransport.Quality(samples: 24, airSteps: 96, bounces: 2, samplesPerPass: 4)

    static func furColoured(_ m: NaturalMaterial) -> LitMaterial { m.material(tintHex: NaturalMaterial.fur.defaultColorHex) }
    /// The weak version: the same colour painted on a plain matte ball.
    static var painted: LitMaterial { LitMaterial(colorHex: NaturalMaterial.fur.defaultColorHex, roughness: 1) }

    /// Real fur lit from behind glows at its edge, brighter than its lit
    /// middle; a ball painted the colour of fur, or covered in velvet, does
    /// not. Measured 2026-12-09 at 24 samples: fur 8.39, painted 0.93,
    /// velvet 2.0 (velvet's grazing sheen catches the back light too).
    @Test func aBackLitFurBallGlowsAtItsRimAndAPaintedOneDoesNot() throws {
        let fur = try Self.rim(Self.rimShot(Self.furColoured(.fur), quality: Self.measured))
        let painted = try Self.rim(Self.rimShot(Self.painted, quality: Self.measured))
        print(String(format: "[fibre] rim over middle: fur %.2f, painted %.2f", fur.ratio, painted.ratio))
        #expect(fur.ratio >= 1.5, "fur's rim \(fur.rim) against its middle \(fur.centre)")
        #expect(painted.ratio < 1.5, "the painted ball fails the bar: \(painted.ratio)")
        #expect(fur.ratio > painted.ratio * 3)
    }

    /// Strands break a furry ball's outline: its silhouette against white
    /// is longer than a smooth ball's of the same size. Measured
    /// 2026-12-09 at 24 samples: 1.51 times (1.32 at 64 samples, where
    /// thin strands average into partial cover).
    @Test func furBreaksItsOutline() throws {
        let fur = try Self.outline(.fur, quality: Self.measured)
        let smooth = try Self.outline(nil, quality: Self.measured)
        let ratio = Double(fur) / Double(max(smooth, 1))
        print(String(format: "[fibre] outline: fur %d, smooth %d (%.2f times)", fur, smooth, ratio))
        #expect(ratio >= 1.3)
    }

    /// While the playhead moves the strands are crossed in fewer, longer
    /// steps; a finished frame takes the most.
    @Test func fibresAreCheaperWhilePlaying() {
        let moving = LightTransport.fibreSteps(.moving), canvas = LightTransport.fibreSteps(.canvas)
        let finished = LightTransport.fibreSteps(.export)
        #expect(moving < canvas && canvas < finished)
        #expect(LightTransport.fibreSteps(.still) == finished)
    }

    /// The editor's own way to fur: an extruded word wearing it grows a
    /// shell of strands over its block, from its outline, and the picture
    /// shows them where the bare block has none.
    @Test func anExtrudedWordInFurGrowsStrandsOverItsBlock() throws {
        let store = ImageStore()
        let furry = Self.furryWords(.fur)
        let layer = try #require(furry.layers.first { $0.name == "Words" })
        let mesh = try #require(DocumentRenderer(forStills: true).litMesh(for: layer, in: furry, store: store))
        #expect(mesh.fibreOutline != nil)
        #expect(mesh.surfaces.contains { $0.layers?.fibre != nil })
        let fur = Shot(try #require(DocumentRenderer().render(furry, store: store)))
        let bare = Shot(try #require(DocumentRenderer().render(Self.furryWords(nil), store: store)))
        // Round the letters' edges: where the bare block meets the wall, the
        // furry one's strands stand.
        var changed = 0, n = 0
        for y in stride(from: 170, to: 340, by: 2) {
            for x in stride(from: 270, to: 670, by: 2) {
                let a = Shot.luma(fur.at(x * fur.width / 960, y * fur.height / 540))
                let b = Shot.luma(bare.at(x * bare.width / 960, y * bare.height / 540))
                n += 1
                if abs(a - b) > 0.04 { changed += 1 }
            }
        }
        print("[fibre] extruded word: \(changed) of \(n) samples changed by its strands")
        #expect(Double(changed) / Double(n) > 0.05)
    }

    /// Pictures to look at while tuning, only when asked
    /// (`PHOTONZ_FIBRE_DUMP=<folder>`).
    @Test func dump() throws {
        guard let folder = ProcessInfo.processInfo.environment["PHOTONZ_FIBRE_DUMP"] else { return }
        let lt = try #require(Self.renderer)
        let q = LightTransport.Quality(samples: Int(ProcessInfo.processInfo.environment["PHOTONZ_FIBRE_SPP"] ?? "") ?? 32,
                                       airSteps: 96, bounces: 2, samplesPerPass: 4)
        let trio = LitStudio.fibreTrio(ball: NaturalMaterial.fur.material(tintHex: nil),
                                       cushion: NaturalMaterial.plush.material(tintHex: nil),
                                       word: NaturalMaterial.felt.material(tintHex: nil))
        let t0 = CFAbsoluteTimeGetCurrent()
        let frame = try #require(lt.render(trio, size: CGSize(width: 960, height: 540), quality: q))
        print("fibre trio \(Int((CFAbsoluteTimeGetCurrent() - t0) * 1000)) ms, gpu \(Int(frame.gpuMS)) ms")
        Self.write(frame.image, folder + "/trio.png")
        var backOnly = LitStudio.rimBall(NaturalMaterial.fur.material(tintHex: nil))
        backOnly.lights.removeFirst()
        if let f = lt.render(backOnly, size: Self.rimSize, quality: q) {
            Self.write(f.image, folder + "/back-only-fur.png")
            let r = try Self.rim(Shot(f.image))
            print(String(format: "back only fur: rim %.4f", r.rim))
        }
        var close = LitStudio.rimBall(NaturalMaterial.fur.material(tintHex: nil))
        close.camera = LitCamera(position: Vec3(0.05, 0.2, 0.42), target: Vec3(0.06, 0.2, 0), fieldOfView: 22)
        if let f = lt.render(close, size: CGSize(width: 640, height: 480), quality: q) {
            Self.write(f.image, folder + "/close-fur.png")
        }
        var smooth: Int?
        for (name, m) in [("matte", NaturalMaterial.softTouchPlastic), ("fur", .fur), ("velvet", .velvet),
                          ("plush", .plush), ("felt", .felt)] {
            var made = m.material(tintHex: NaturalMaterial.fur.defaultColorHex)
            if name == "matte" { made = LitMaterial(colorHex: NaturalMaterial.fur.defaultColorHex, roughness: 1) }
            let f = try #require(lt.render(LitStudio.rimBall(made), size: Self.rimSize, quality: q))
            Self.write(f.image, folder + "/rim-\(name).png")
            let r = try Self.rim(Shot(f.image))
            let line = try Self.outline(name == "matte" ? nil : m, quality: q)
            if name == "matte" { smooth = line }
            print(String(format: "rim %@: centre %.4f rim %.4f ratio %.2f outline %d (%.2fx smooth)", name, r.centre,
                         r.rim, r.ratio, line, Double(line) / Double(max(smooth ?? 1, 1))))
        }
    }

    /// A word extruded in `material`, standing in front of a pale wall under
    /// the document's real light: the editor's own way to fur.
    static func furryWords(_ material: NaturalMaterial?, text: String = "Soft",
                           colour: String = "#C9A27E") -> PhotonzDocument {
        var words = Layer(name: "Words", content: .text(TextContent(string: text, fontSize: 150, colorHex: colour)),
                          frame: CGRect(x: 260, y: 160, width: 420, height: 190))
        var e = Extrusion(depth: 50, bevel: 6, finish: .matte, edge: .round)
        e.wear(material)
        words.extrusion = e
        var d = RealLightDocumentTests.document(kind: .spot, angle: 210, altitude: 40, piece: words, haze: 0)
        d.light?.softness = 0.3
        return d
    }

    @Test func dumpVariants() throws {
        guard let folder = ProcessInfo.processInfo.environment["PHOTONZ_FIBRE_DUMP"] else { return }
        let lt = try #require(Self.renderer)
        let base = try #require(NaturalMaterial.fur.material(tintHex: "#000000").surface?.fibre)
        var variants: [(String, LitFibre)] = []
        var straight = base; straight.lie = 0; straight.curl = 0; straight.clumping = 0
        variants.append(("straight", straight))
        var noClump = base; noClump.clumping = 0
        variants.append(("noclump", noClump))
        var noLie = base; noLie.lie = 0
        variants.append(("nolie", noLie))
        variants.append(("base", base))
        for (name, fibre) in variants {
            var m = NaturalMaterial.fur.material(tintHex: "#000000")
            m.surface?.fibre = fibre
            var scene = LitStudio.rimBall(m)
            scene.lights = []
            scene.ambient = 0
            scene.backgroundHex = "#FFFFFF"
            scene.backgroundIntensity = 1
            let f = try #require(lt.render(scene, size: Self.rimSize, quality: Self.measured))
            Self.write(f.image, folder + "/var-\(name).png")
        }
    }

    @Test func dumpSpeed() throws {
        guard ProcessInfo.processInfo.environment["PHOTONZ_FIBRE_DUMP"] != nil else { return }
        let lt = try #require(Self.renderer)
        let soft = LitStudio.fibreTrio(ball: NaturalMaterial.fur.material(tintHex: nil),
                                       cushion: NaturalMaterial.plush.material(tintHex: nil),
                                       word: NaturalMaterial.felt.material(tintHex: nil))
        let plain = LitStudio.fibreTrio(ball: NaturalMaterial.velvet.material(tintHex: nil),
                                        cushion: NaturalMaterial.velvet.material(tintHex: nil),
                                        word: NaturalMaterial.velvet.material(tintHex: nil))
        for (qn, q) in [("moving", LightTransport.Quality.moving), ("canvas", .canvas), ("export", .export)] {
            for (n, scene) in [("velvet", plain), ("fibres", soft)] {
                let size = CGSize(width: 1920, height: 1080)
                _ = lt.render(scene, size: size, quality: q)
                var ms: [Double] = []
                for _ in 0..<3 { if let f = lt.render(scene, size: size, quality: q) { ms.append(f.wallMS) } }
                print("speed 1080p \(qn) \(n): wall \(ms.map { Int($0) }) ms")
            }
        }
    }

    /// A five second turntable of the trio for the audit, only when asked
    /// (`PHOTONZ_FIBRE_TURN=<folder>`, frames `turn-000.png` on, 24 a second).
    @Test func dumpTurntable() throws {
        guard let folder = ProcessInfo.processInfo.environment["PHOTONZ_FIBRE_TURN"] else { return }
        let lt = try #require(Self.renderer)
        let q = LightTransport.Quality(samples: 24, airSteps: 96, bounces: 2, samplesPerPass: 4)
        let velvet = ProcessInfo.processInfo.environment["PHOTONZ_FIBRE_TURN_VELVET"] != nil
        for i in 0..<120 {
            let turn = Double(i) * 3
            let scene = velvet
                ? LitStudio.fibreTrio(ball: NaturalMaterial.velvet.material(tintHex: NaturalMaterial.fur.defaultColorHex),
                                      cushion: NaturalMaterial.velvet.material(tintHex: NaturalMaterial.plush.defaultColorHex),
                                      word: NaturalMaterial.velvet.material(tintHex: NaturalMaterial.felt.defaultColorHex),
                                      turn: turn)
                : LitStudio.fibreTrio(ball: NaturalMaterial.fur.material(tintHex: nil),
                                      cushion: NaturalMaterial.plush.material(tintHex: nil),
                                      word: NaturalMaterial.felt.material(tintHex: nil), turn: turn)
            let f = try #require(lt.render(scene, size: CGSize(width: 960, height: 540), quality: q))
            Self.write(f.image, folder + String(format: "/turn-%03d.png", i))
        }
    }

    @Test func dumpDocument() throws {
        guard let folder = ProcessInfo.processInfo.environment["PHOTONZ_FIBRE_DUMP"] else { return }
        let store = ImageStore()
        for (name, m) in [("matte", NaturalMaterial?.none), ("fur", .fur), ("plush", .plush), ("felt", .felt)] {
            let t0 = CFAbsoluteTimeGetCurrent()
            let image = try #require(DocumentRenderer(forStills: true).render(Self.furryWords(m), store: store))
            print("doc \(name) \(Int((CFAbsoluteTimeGetCurrent() - t0) * 1000)) ms")
            Self.write(image, folder + "/doc-\(name).png")
        }
    }
}
