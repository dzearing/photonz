import CoreGraphics
import Foundation
import PhotonzCore
@testable import PhotonzRender
import Testing

/// What the car materials do to a picture, measured under the studio preset
/// on the sphere of `CarStudio` (`car-materials-and-studio-light-clear-coat-metall`).
@Suite("Car materials, rendered", .serialized)
struct CarMaterialRenderTests {
    typealias Shot = NaturalMaterialRenderTests.Shot
    static let size = CGSize(width: 640, height: 320)
    static let quality = LightTransport.Quality(samples: 16, airSteps: 4, bounces: 2, samplesPerPass: 8)
    nonisolated(unsafe) static let renderer = LightTransport()

    /// The ball close up, wearing `material` in `hex` tuned as `tuning`.
    static func ball(_ material: NaturalMaterial, _ hex: String, tuning: MaterialTuning? = nil,
                     radius: Double = 0.07, size: CGSize = CGSize(width: 480, height: 480),
                     inside: LitMesh? = nil, light: SceneLight = .studio,
                     quality: LightTransport.Quality = quality) throws -> Shot {
        Shot(try ballPicture(material, hex, tuning: tuning, radius: radius, size: size, inside: inside, light: light,
                             quality: quality))
    }

    static func ballPicture(_ material: NaturalMaterial, _ hex: String, tuning: MaterialTuning? = nil,
                            radius: Double = 0.07, size: CGSize = CGSize(width: 480, height: 480),
                            inside: LitMesh? = nil, shell: Bool = true, matteFloor: Bool = false,
                            look: ModelerPartLook? = nil,
                            light: SceneLight = .studio, quality: LightTransport.Quality = quality) throws -> CGImage {
        let lt = try #require(renderer)
        let mesh = CarStudio.ballMesh()
        var lit = CarStudio.lit(mesh, color: LightTransport.linear(LitMaterial(colorHex: hex).rgb))
        lit = lit.wearing(finish: { _ in tuning }) { _ in material }
        if let look {
            let part = UUID()
            lit.surfaceParts = lit.surfaces.map { _ in part }
            lit = lit.looking([part: look], base: hex, finish: { _ in tuning }) { _ in material }
        }
        lit.inMetres = false
        var scene = CarStudio.scene(light: light)
        scene.solids = [scene.solids[0],
                        LitSolid(name: "Ball", shape: .mesh("Ball", size: Vec3(radius * 2, radius * 2, radius * 2)),
                                 position: Vec3(0, radius, 0))]
        scene.camera = LitCamera(position: Vec3(0, radius * 2.2, radius * 9), target: Vec3(0, radius, 0), fieldOfView: 16)
        var meshes = ["Ball": lit]
        if let inside {
            meshes["Inside"] = inside
            let e = inside.extent
            scene.solids.append(LitSolid(name: "Inside", shape: .mesh("Inside", size: Vec3(Double(e.x), Double(e.y), Double(e.z))),
                                         position: Vec3(0, radius, 0)))
        }
        if !shell { scene.solids.removeAll { $0.name == "Ball" } }
        if matteFloor { scene.solids[0].material = LitMaterial(colorHex: "#808080", roughness: 1, metalness: 0) }
        let frame = try #require(lt.render(scene, size: size, quality: quality, meshes: meshes))
        return frame.image
    }

    static func mean(_ shot: Shot, x: ClosedRange<Int>, y: ClosedRange<Int>) -> Double {
        var sum = 0.0, n = 0.0
        for j in y { for i in x { sum += Shot.luma(shot.at(i, j)); n += 1 } }
        return sum / n
    }

    /// Where the ball shows no soft box: low on its front, right of middle.
    static let quiet = (x: 225...275, y: 255...290)

    @Test(arguments: [NaturalMaterial.rubber, .softTouchPlastic])
    func blackMatteThingsAreBlack(_ material: NaturalMaterial) throws {
        let black = Self.mean(try Self.ball(material, "#050505"), x: Self.quiet.x, y: Self.quiet.y)
        let gloss = Self.mean(try Self.ball(.glossyPlastic, "#050505"), x: Self.quiet.x, y: Self.quiet.y)
        print("[car] black \(material.rawValue) \(black) against gloss \(gloss)")
        #expect(black - gloss < 0.02)
    }

    /// How far apart neighbouring pixels read, over the ball's front.
    static func grain(_ shot: Shot, x: ClosedRange<Int> = 150...330, y: ClosedRange<Int> = 190...300) -> Double {
        var sum = 0.0, n = 0.0
        for j in y { for i in x.lowerBound..<x.upperBound {
            sum += abs(Shot.luma(shot.at(i, j)) - Shot.luma(shot.at(i + 1, j)))
            n += 1
        } }
        return sum / n
    }

    /// A soft box mirrored in a glossy floor and that floor mirrored in
    /// glass is a patch of light, not salt: each pixel's samples that the
    /// glass reflected all took the same way off the floor, so one pixel
    /// found the box every time and its neighbour never.
    @Test func aFloorMirroredInGlassIsNotSpeckled() throws {
        let lt = try #require(Self.renderer)
        let image = try #require(CarStudio.traced(lt, .tintedGlass, hex: NaturalMaterial.tintedGlass.defaultColorHex,
                                                  quality: .export, size: CGSize(width: 960, height: 480)))
        let shot = Shot(image)
        let x = 375...392, y = 275...284
        let grain = Self.grain(shot, x: x, y: y), bright = Self.mean(shot, x: x, y: y)
        print("[car] floor in glass: grain \(grain) of \(bright)")
        #expect(grain < bright * 0.06)
    }

    @Test func flakeSparklesMoreTheMoreOfItThereIs() throws {
        let solid = Self.grain(try Self.ball(.carPaint, "#0B3C6E", tuning: MaterialTuning(flake: 0)))
        let some = Self.grain(try Self.ball(.carPaint, "#0B3C6E", tuning: MaterialTuning(flake: 0.3, flakeSize: 0.001)))
        let lots = Self.grain(try Self.ball(.carPaint, "#0B3C6E", tuning: MaterialTuning(flake: 1, flakeSize: 0.001)))
        print("[car] grain: solid \(solid), some flake \(some), all flake \(lots)")
        #expect(some > solid * 1.5)
        #expect(lots > some * 1.2)
    }

    @Test func carbonShowsItsWeave() throws {
        let woven = Self.grain(try Self.ball(.carbonFiber, "#55575B", tuning: MaterialTuning(weave: 0.006)))
        let plastic = Self.grain(try Self.ball(.glossyPlastic, "#1B1C1E"))
        print("[car] weave grain \(woven) against plastic \(plastic)")
        #expect(woven > plastic * 3)
    }

    @Test func glossSharpensTheCoat() throws {
        // The sharpest step in the picture of the ball is the edge of a soft
        // box in the coat: a satin one has none.
        func edge(_ gloss: Double) throws -> Double {
            let shot = try Self.ball(.carPaint, "#101010", tuning: MaterialTuning(flake: 0, gloss: gloss))
            var most = 0.0
            for j in 90...330 { for i in 130...350 {
                most = max(most, abs(Shot.luma(shot.at(i + 2, j)) - Shot.luma(shot.at(i, j))))
            } }
            return most
        }
        let mirror = try edge(1), satin = try edge(0)
        print("[car] coat edge: mirror \(mirror), satin \(satin)")
        #expect(mirror > satin * 2)
    }

    @Test func aLightLightsTheFloorInItsColour() throws {
        let on = try Self.ball(.light, "#FF2A1A", tuning: MaterialTuning(brightness: 4))
        let off = try Self.ball(.rubber, "#FF2A1A")
        let a = on.at(240, 440), b = off.at(240, 440)
        print("[car] floor in front: lit \(a), unlit \(b)")
        #expect(a.x - a.y > (b.x - b.y) + 0.02)
    }

    /// Upright stripes, black and white, on a card through the ball's middle.
    static func stripes() -> LitMesh {
        var mesh = PrimitiveMesh()
        let wide: Float = 0.08, tall: Float = 0.06, count = 8
        for k in 0..<count {
            let x0 = -wide / 2 + wide * Float(k) / Float(count), x1 = x0 + wide / Float(count)
            let base = UInt32(mesh.positions.count)
            for p in [SIMD2(x0, -tall / 2), SIMD2(x1, -tall / 2), SIMD2(x1, tall / 2), SIMD2(x0, tall / 2)] {
                mesh.positions.append(SIMD3(p.x, p.y, 0))
                mesh.normals.append(SIMD3(0, 0, 1))
                mesh.uvs.append(.zero)
            }
            mesh.surfaces.append(.init(name: k % 2 == 0 ? "White" : "Black",
                                       indices: [base, base + 1, base + 2, base, base + 2, base + 3]))
        }
        mesh.extent = SIMD3(wide, tall, 0.001)
        var lit = CarStudio.lit(mesh)
        for i in lit.surfaces.indices {
            let v: Float = lit.surfaceNames[i] == "White" ? 0.8 : 0.03
            lit.surfaces[i].color = SIMD3(v, v, v)
            lit.surfaces[i].roughness = 0.8
        }
        lit.extent = SIMD3(wide, tall, 0.001)
        return lit
    }

    /// The car reel's draft 2 hid its whole interior behind its windows: at
    /// least 30 percent of what can be told apart with the glass gone must
    /// still be told apart through it, in a canopy modelled as one solid.
    @Test func theInteriorReadsThroughTintedGlass() throws {
        func contrast(_ shot: Shot) -> Double {
            // White stripes against the black ones beside them.
            var values: [Double] = []
            for i in 180...300 { values.append(Self.mean(shot, x: i...i, y: 225...275)) }
            let sorted = values.sorted(), n = sorted.count / 4
            return sorted.suffix(n).reduce(0, +) / Double(n) - sorted.prefix(n).reduce(0, +) / Double(n)
        }
        let bare = contrast(Shot(try Self.ballPicture(.tintedGlass, "#1F262B", inside: Self.stripes(), shell: false)))
        let through = contrast(Shot(try Self.ballPicture(.tintedGlass, "#1F262B", inside: Self.stripes())))
        let clear = contrast(Shot(try Self.ballPicture(.clearGlass, "#1F262B", inside: Self.stripes())))
        LightTransportDumpTests.write(try Self.ballPicture(.tintedGlass, "#1F262B", size: CGSize(width: 960, height: 960),
                                                           inside: Self.stripes(), quality: .still), "close/interior.png")
        print("[car] interior contrast: bare \(bare), tinted \(through) (\(Int(through / bare * 100)) percent), clear glass \(clear)")
        #expect(bare > 0.05)
        #expect(through > bare * 0.3)
    }

    /// Window glass only ever takes light away: a windscreen let the light
    /// straight through and also threw it as a bent glass ball does, so a
    /// white blob sat on the dashboard of the car reel (2026-12-19).
    @Test func windowGlassThrowsNoBrightPatch() throws {
        func brightest(_ picture: CGImage) -> Double {
            let shot = Shot(picture)
            var most = 0.0
            // The floor under the ball and round it, a small patch at a time.
            for j in stride(from: 395, to: 470, by: 6) { for i in stride(from: 20, to: 460, by: 6) {
                most = max(most, Self.mean(shot, x: i...(i + 5), y: j...(j + 5)))
            } }
            return most
        }
        // A matte floor mirrors nothing, so what is brighter there is light.
        func floor(_ material: NaturalMaterial, _ tuning: MaterialTuning? = nil, shell: Bool = true) throws -> Double {
            brightest(try Self.ballPicture(material, "#FFFFFF", tuning: tuning, shell: shell, matteFloor: true))
        }
        let bare = try floor(.tintedGlass, shell: false), window = try floor(.tintedGlass, MaterialTuning(tint: 0.05))
        let ball = try floor(.clearGlass)
        print("[car] brightest floor: bare \(bare), under a window \(window), under a glass ball \(ball)")
        #expect(window < bare * 1.05)
        #expect(ball > bare * 1.03, "a glass ball still gathers light")
    }

    /// A car's windscreen keyed from grey primer to tinted glass went white
    /// in one frame, half way, and stayed so for most of a second (the car
    /// reel, 2026-12-19): its solid half wore the pane's own pale tint. It
    /// darkens into glass now, never brighter than it was at either end.
    @Test(arguments: [NaturalMaterial.glossyPlastic, .softTouchPlastic])
    func aPanelTurnsIntoWindowGlassWithoutAFlash(_ primer: NaturalMaterial) throws {
        let steps = [0.0, 0.2, 0.4, 0.48, 0.52, 0.6, 0.7, 0.8, 0.9, 1.0]
        let seen = try steps.map { t in
            Self.mean(Shot(try Self.ballPicture(primer, "#4A4D52", inside: Self.stripes(),
                                                look: ModelerPartLook(colorHex: "#4A4D52", material: primer,
                                                                      dissolvingTo: t > 0 ? .tintedGlass : nil, mix: t))),
                      x: 180...300, y: 225...275)
        }
        print("[car] \(primer.rawValue) to window: \(seen.map { String(format: "%.3f", $0) })")
        let brightest = max(seen[0], seen[seen.count - 1])
        for v in seen { #expect(v < brightest + 0.04) }
        #expect(abs(seen[4] - seen[3]) < 0.02, "it jumped half way")
    }

    /// A new picture's untouched white page is not a backdrop anybody chose:
    /// the studio's sweep runs up over it, where it stood behind the floor
    /// as a white wall with a hard line across the picture.
    @Test func theStudioStandsInFrontOfANewPicturesBlankPage() throws {
        let canvas = CGSize(width: 320, height: 180)
        func page(mark: Bool) throws -> CGImage {
            let context = try #require(CGContext(data: nil, width: 320, height: 180, bitsPerComponent: 8, bytesPerRow: 0,
                                                 space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
            context.fill(CGRect(origin: .zero, size: canvas))
            if mark {
                context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
                context.fill(CGRect(x: 10, y: 10, width: 4, height: 4))
            }
            return try #require(context.makeImage())
        }
        func wall(_ image: CGImage?) throws -> Double {
            let store = ImageStore()
            var document = PhotonzDocument(canvasSize: canvas)
            if let image {
                document.layers = [Layer(name: "Background", content: .image(store.register(image)),
                                         frame: CGRect(origin: .zero, size: canvas))]
            }
            document.setStudioLight()
            let shot = Shot(try #require(DocumentRenderer().render(document, store: store)))
            // Along the top of the picture, where the wall shows.
            return Self.mean(shot, x: 120...200, y: 8...20)
        }
        let none = try wall(nil), blank = try wall(page(mark: false)), marked = try wall(page(mark: true))
        print("[car] studio wall: no page \(none), blank page \(blank), a page with a mark \(marked)")
        #expect(abs(blank - none) < 0.02)
        #expect(marked > none + 0.2, "a page somebody drew on is their backdrop")
    }
}
