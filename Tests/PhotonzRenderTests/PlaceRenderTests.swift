import CoreGraphics
import CoreImage
import Foundation
import Testing
@testable import PhotonzCore
@testable import PhotonzRender

/// A modelled solid photographed as a place under a sun and sky, its lamps
/// lit (`DocumentRenderer+Place`, `LitMeshLamps`).
@Suite("Modelled places by daylight and lamplight", .serialized)
struct PlaceRenderTests {
    /// A white room 4 by 4 by 2.6 open to the sky on its left through one
    /// window, `lamps` in it, seen from its front right corner.
    static func room(_ lamps: [(LampSpec, Vec3)] = [], hour: Double, window: Bool = true) throws -> (PhotonzDocument, ImageStore) {
        var boxes: [(String, Vec3, Vec3, LampSpec?)] = [
            ("Floor", Vec3(-2.2, 0, -2.2), Vec3(2.2, 0.05, 2.2), nil), ("Ceiling", Vec3(-2.2, 2.6, -2.2), Vec3(2.2, 2.8, 2.2), nil),
            ("Back", Vec3(-2.2, 0.05, -2.2), Vec3(2.2, 2.6, -2), nil), ("Front", Vec3(-2.2, 0.05, 2), Vec3(2.2, 2.6, 2.2), nil),
            ("Right", Vec3(2, 0.05, -2), Vec3(2.2, 2.6, 2), nil), ("Sill", Vec3(-2.2, 0.05, -2), Vec3(-2, window ? 0.9 : 1.7, 2), nil),
            ("Lintel", Vec3(-2.2, window ? 2.2 : 1.7, -2), Vec3(-2, 2.6, 2), nil)]
        if window {
            boxes += [("Left", Vec3(-2.2, 0.9, -2), Vec3(-2, 2.2, -0.8), nil), ("Near", Vec3(-2.2, 0.9, 0.6), Vec3(-2, 2.2, 2), nil)]
        }
        for (spec, at) in lamps {
            let (foot, size) = spec.box(at: at, size: spec.kind.standardSize)
            boxes.append((spec.kind.title, Vec3(foot.x - size.x / 2, foot.y, foot.z - size.z / 2),
                          Vec3(foot.x + size.x / 2, foot.y + size.y, foot.z + size.z / 2), spec))
        }
        var bodies: [ModelRef: ModelerBody] = [:], parts: [ModelerPart] = []
        for (name, lo, hi, lamp) in boxes {
            var body = ModelerBody()
            try body.run(PlantSpec.boxSteps(at: Vec3((lo.x + hi.x) / 2, lo.y, (lo.z + hi.z) / 2), size: hi - lo))
            let ref = ModelRef(fileExtension: ModeledSolid.fileExtension)
            bodies[ref] = body
            var part = ModelerPart(name: name, body: ref)
            part.lamp = lamp
            parts.append(part)
        }
        let tree = ModelerPartTree(parts), assembly = ModelerAssembly(loose: nil, tree: tree) { bodies[$0] }
        let made = try #require(PrimitiveModel.make(assembly, colorHex: "#E8E6E0"))
        let store = ImageStore(), asset = ModelRef(fileExtension: made.fileExtension)
        store.register(model: made.data, as: asset)
        var content = ModelContent(asset: asset, materials: made.materials)
        var solid = ModeledSolid(body: ModelRef(fileExtension: ModeledSolid.fileExtension), colorHex: "#E8E6E0")
        solid.partTree = tree
        solid.partNodes = true
        content.modeled = solid
        for (id, split) in assembly.body.mesh(detail: .coarse).splitting(by: { assembly.part(ofSurface: $0)?.id }) {
            guard let growth = parts.first(where: { $0.id == id })?.growth, let faces = PlantFaces(box: split) else { continue }
            content.wear(growth.dress(faces))
        }
        let eye = Vec3(1.4, 1.5, 1.7), target = Vec3(-0.4, 1.2, -2), d = eye - target
        var camera = ModelerCamera.framing(Vec3(-1, 0, -1), Vec3(1, 2, 1))
        camera.target = target
        camera.distance = d.length
        camera.yaw = atan2(d.x, d.z)
        camera.pitch = asin(d.y / d.length)
        camera.fieldOfView = 60
        camera.parallel = false
        content.placeCamera = camera
        var doc = PhotonzDocument(canvasSize: CGSize(width: 192, height: 108))
        let poster = store.register(try #require(Self.grey()))
        var layer = Layer(name: "Room", content: .image(poster), frame: CGRect(x: 40, y: 20, width: 100, height: 60))
        layer.model = content
        doc.layers = [layer]
        var day = Daylight.standard
        day.hour = hour
        doc.setDaylight(on: true, day: day)
        return (doc, store)
    }

    static func grey() -> CGImage? {
        CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
    }

    /// Mean brightness of part of a picture (0 to 1 each way, from the top left).
    static func tone(_ image: CGImage, _ part: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1)) -> Double {
        let W = CGFloat(image.width), H = CGFloat(image.height)
        guard let cut = image.cropping(to: CGRect(x: part.minX * W, y: part.minY * H, width: part.width * W, height: part.height * H))
        else { return -1 }
        let t = DaylightRenderTests.tone(cut)
        return (0.2126 * t.x + 0.7152 * t.y + 0.0722 * t.z) / 255
    }

    static func draw(_ doc: PhotonzDocument, _ store: ImageStore) throws -> CGImage {
        try #require(DocumentRenderer(compositing: .sRGB).render(doc, store: store))
    }

    @Test("The layer is the whole view from its camera: the window brightest, floor to ceiling in the frame")
    func showsTheView() throws {
        let (doc, store) = try Self.room(hour: 16)
        let image = try Self.draw(doc, store)
        #expect(image.width == 192 && image.height == 108)
        // The window, where the camera sees it, against the back wall.
        let camera = try #require(doc.layers[0].model?.placeCamera).photographed
        let at = try #require(camera.project(Vec3(-2, 1.6, -0.3), in: CGSize(width: 192, height: 108)))
        let window = CGRect(x: at.x / 192 - 0.02, y: at.y / 108 - 0.03, width: 0.04, height: 0.06)
        let wall = Self.tone(image, CGRect(x: 0.6, y: 0.4, width: 0.2, height: 0.15))
        #expect(Self.tone(image, window) > 0.75)
        #expect(Self.tone(image, window) > wall + 0.1)
        #expect(wall > 0.25 && wall < 0.88, "\(wall)")
        // Every corner of the frame is drawn: no box floating in it.
        for x in [0.0, 0.95] { for y in [0.0, 0.93] { #expect(Self.tone(image, CGRect(x: x, y: y, width: 0.05, height: 0.07)) > 0.05) } }
        let read = try #require(DocumentRenderer.placeReading(of: doc.layers[0].id, in: doc))
        #expect(read.ev > 7 && read.ev < 13)
    }

    @Test("Its small picture in the layers list is the same photograph, exposed alike")
    func thumbnail() throws {
        let (doc, store) = try Self.room(hour: 15)
        let id = try #require(doc.placeLayers.first?.id)
        let whole = try Self.draw(doc, store)
        let small = try #require(DocumentRenderer().thumbnail(for: id, in: doc, store: store, maxDimension: 80, minimumAspect: 0.25))
        let a = Self.tone(whole), b = Self.tone(small)
        #expect(abs(a - b) < 0.12, "\(a) \(b) \(small.width)x\(small.height)")
        #expect(Self.greys(small).max() ?? 0 > (Self.greys(small).min() ?? 0) + 0.2)
    }

    @Test("The modelling view's Rendered picture is taken from its own camera, without touching the document, and stops when told")
    func renderedView() throws {
        var (doc, store) = try Self.room(hour: 16)
        let id = doc.layers[0].id, size = CGSize(width: 192, height: 108)
        let camera = try #require(doc.layers[0].model?.placeCamera)
        let renderer = DocumentRenderer(compositing: .sRGB)
        let from = try #require(renderer.renderedView(of: id, in: doc, store: store, camera: camera, size: size, sharpness: .clear))
        #expect(from.width == 192 && from.height == 108)
        // The same view as the picture's: the same brightness.
        let picture = try Self.draw(doc, store)
        #expect(abs(Self.tone(from) - Self.tone(picture)) < 0.03)
        // Another camera, another picture; the document's own stays put.
        var turned = camera
        turned.yaw += 1.2
        let other = try #require(renderer.renderedView(of: id, in: doc, store: store, camera: turned, size: size, sharpness: .rough))
        let apart = zip(Self.greys(other), Self.greys(from)).map { abs($0 - $1) }
        #expect(apart.reduce(0, +) / Double(apart.count) > 0.03)
        // With no sky of its own it is seen under the one handed in.
        doc.setDaylight(on: false)
        #expect(renderer.renderedView(of: id, in: doc, store: store, camera: camera, size: size, sharpness: .rough) != nil)
        #expect(!doc.hasDaylight)
        // Told to stop, it makes nothing.
        #expect(renderer.renderedView(of: id, in: doc, store: store, camera: camera, size: size, sharpness: .sharp,
                                      givesUp: { true }) == nil)
    }

    @Test("At night the lamps light it: their share by their lumens, brightest round them, and dark when they are off",
          arguments: [LampKind.table, .pendant, .downlight, .sconce, .strip])
    func lampsLightIt(kind: LampKind) throws {
        let at: Vec3 = switch kind {
        case .pendant, .downlight: Vec3(-0.4, 2.6, -0.8)
        case .sconce: Vec3(-0.6, 1.6, -2)
        case .strip: Vec3(-0.4, 1.8, -1.9)
        default: Vec3(-0.4, 0.05, -1)
        }
        let spec = LampSpec(kind: kind, lumens: 800)
        var (doc, store) = try Self.room([(spec, at)], hour: 1, window: false)
        // One exposure for all three, so they can be compared.
        doc.setPhoto { $0.ev = 5; $0.kelvin = 2700; $0.look = .neutral }
        let id = try #require(doc.layers[0].model?.modeled?.partTree.parts.first { $0.lamp != nil }?.id)
        func seen(level: Double) throws -> Double {
            var d = doc
            d.updateLayer(id: d.layers[0].id) { layer in
                guard var tree = layer.model?.modeled?.partTree else { return }
                _ = tree.update(id) { $0.lamp?.level = level }
                layer.model?.modeled?.partTree = tree
            }
            return Self.tone(try Self.draw(d, store))
        }
        let full = try seen(level: 1), half = try seen(level: 0.3), off = try seen(level: 0)
        #expect(full > 0.12, "\(kind): \(full)")
        #expect(full > half + 0.02 && half > off + 0.01, "\(kind): \(full) \(half) \(off)")
        #expect(off < 0.01)
    }

    @Test("A shade glows with the bulb in it and lets its light through")
    func shadesGlow() throws {
        let spec = LampSpec(kind: .floor, lumens: 900)
        let (doc, _) = try Self.room([(spec, Vec3(-0.4, 0.05, -1))], hour: 1, window: false)
        let model = try #require(doc.layers[0].model)
        let made = LampSpec(kind: .floor).grow(size: LampKind.floor.standardSize)
        #expect(made.surfaceNames.contains(LampSpec.shade))
        #expect(model.modeled?.lamps.count == 1)
        var lit = try #require(PrimitiveModel.litMesh(made, colorHex: "#EFE7D8")).wearing(.fabric)
        let part = UUID()
        lit.surfaceParts = lit.surfaces.map { _ in part }
        let (mesh, lights) = lit.lighting([part: spec])
        #expect(lights.count == 1)
        #expect(mesh.surfaces.allSatisfy { $0.layers?.translucency == LitMesh.shadeLetsThrough })
        // The bulb's own faces are gone, and only those.
        #expect(mesh.triangleCount < lit.triangleCount && mesh.triangleCount > lit.triangleCount / 2)
        let off = lit.lighting([part: LampSpec(kind: .floor, level: 0)])
        #expect(off.lights.isEmpty && off.mesh.triangleCount == lit.triangleCount)
    }

    @Test("A glowing surface is a real light: the camera's exposure dims it with the rest, and it lights a dark room")
    func glowingSurfacesAreExposed() throws {
        var (doc, store) = try Self.room(hour: 1, window: false)
        // The whole right wall a lit panel, out of the camera's sight.
        let model = try #require(doc.layers[0].model), solid = try #require(model.modeled)
        let right = try #require(solid.partTree.parts.first { $0.name == "Right" }?.id)
        let faces = solid.partTree.parts.firstIndex { $0.id == right }.map { at in
            model.materials.filter { (Int($0.dropFirst(4)) ?? -1) / ModelerAssembly.block == at }
        } ?? []
        #expect(!faces.isEmpty)
        doc.updateLayer(id: doc.layers[0].id) { layer in
            for face in faces {
                layer.model?.wear(.light, on: face)
                layer.model?.tune(MaterialTuning(brightness: 1), on: face)
            }
        }
        func seen(_ ev: Double?) throws -> Double {
            var d = doc
            d.setPhoto { $0.ev = ev; $0.kelvin = 6500; $0.look = .neutral }
            return Self.tone(try Self.draw(d, store), CGRect(x: 0.45, y: 0.4, width: 0.2, height: 0.15))
        }
        let open = try seen(8), shut = try seen(11), metered = try seen(nil)
        #expect(open > shut * 2, "\(open) \(shut)")
        #expect(metered > 0.25, "\(metered)")
    }

    @Test("A small bright bulb lights its room cleanly: it is aimed at, not stumbled on, and gives the light it should")
    func smallBulbsAreAimedAt() throws {
        // The room's lit panel again, but a bulb the size of a cherry.
        func lit(_ aimed: Bool, samples: Int, lamp: Bool = false) throws -> CGImage {
            var scene = DaylightRenderTests.room(1, window: false)
            var bulb = LitMesh(positions: [], normals: [], uvs: [], surfaceOfTriangle: [], surfaces: [], surfaceNames: [nil],
                               extent: SIMD3(repeating: 0.024))
            let n = 12, r: Float = 0.012
            func at(_ i: Int, _ j: Int) -> SIMD3<Float> {
                let v = Float(i) / Float(n) * .pi, h = Float(j) / Float(n) * 2 * .pi
                return SIMD3(sin(v) * cos(h), cos(v), sin(v) * sin(h))
            }
            for i in 0..<n { for j in 0..<n {
                for q in [at(i, j), at(i, j + 1), at(i + 1, j + 1), at(i, j), at(i + 1, j + 1), at(i + 1, j)] {
                    bulb.positions.append(q * r); bulb.normals.append(q); bulb.uvs.append(SIMD2(0, 0))
                }
                bulb.surfaceOfTriangle += [0, 0]
            } }
            var glow = LitMesh.Surface(color: SIMD3(1, 1, 1), roughness: 0.9)
            glow.layers = NaturalMaterial.light.material(tintHex: nil, finish: MaterialTuning(gloss: 0, brightness: 60)).surface
            bulb.surfaces = [glow]
            let size = Double(r) * 2
            // As a lamp: a ball this bright (thousands of candelas a square
            // metre) gives pi times that from each square metre of it.
            let lumens = 60 * LitGlow.radianceAtFull * 1000 * .pi * 4 * .pi * Double(r * r)
            if lamp { scene.lights = [.bulb(at: Vec3(0.2, 1.9, -0.6), lumens: lumens, kelvin: 6500)] }
            else { scene.solids.append(LitSolid(name: "bulb", shape: .mesh("bulb", size: Vec3(size, size, size)), position: Vec3(0.2, 1.9, -0.6),
                                         material: LitMaterial(colorHex: "#FFFFFF"))) }
            scene.photo = LitPhoto(ev: 2, kelvin: 6500, look: .neutral)
            let lt = try #require(LightTransport())
            lt.aimsAtGlows = aimed
            lt.smoothsBouncedLight = false
            lt.smoothsSharpLight = false
            return try #require(lt.render(scene, size: CGSize(width: 160, height: 90), quality: .placed(samples: samples), meshes: ["bulb": bulb])).image
        }
        func light(_ image: CGImage) -> [Double] { Self.greys(image).map { pow($0, 2.2) } }
        // Enough to tell them five times over. At 4096 and 512 this one test
        // held a GitHub runner's graphics chip for nearly ten minutes.
        let truth = light(try lit(true, samples: 512, lamp: true)), aimed = light(try lit(true, samples: 128)), chance = light(try lit(false, samples: 128))
        func off(_ a: [Double]) -> (noise: Double, mean: Double) {
            let gaps = zip(a, truth).map { $0 - $1 }, n = Double(a.count)
            return ((gaps.reduce(0) { $0 + $1 * $1 } / n).squareRoot(), gaps.reduce(0, +) / n)
        }
        let level = truth.reduce(0, +) / Double(truth.count)
        print("[place] bulb \(level) aimed \(off(aimed)) chance \(off(chance))")
        #expect(level > 0.02)
        #expect(abs(off(aimed).mean) < level * 0.08, "\(off(aimed)) of \(level)")
        #expect(off(aimed).noise < off(chance).noise * 0.5, "\(off(aimed)) against \(off(chance))")
    }

    @Test("A small bright window in a dark room stays a window: the lens's glow keeps close round it")
    func windowsDoNotFlood() throws {
        var scene = DaylightRenderTests.room(13)
        scene.photo = LitPhoto(ev: 4, kelvin: 6500, look: .neutral)
        scene.lens = LitLens(bloom: 0, flare: 0, vignette: 0)
        let size = CGSize(width: 240, height: 135)
        let bare = Self.tone(try DaylightRenderTests.take(scene, samples: 64, size: size).image)
        scene.lens = DocumentRenderer.placeLens
        let seen = Self.tone(try DaylightRenderTests.take(scene, samples: 64, size: size).image)
        #expect(seen >= bare - 0.01 && seen < bare + 0.03, "\(seen) against \(bare)")
    }

    @Test("With many lamps one is picked for each look, and the room is as bright as with every one looked at")
    func manyLampsAddUp() throws {
        let day = DaylightRenderTests.day(1)
        var scene = DaylightRenderTests.room(1, window: false)
        scene.daylight = day
        scene.photo = LitPhoto(ev: 6, kelvin: 2700, look: .neutral)
        // Eight bulbs of 100 lumens in one place are one of 800.
        let at = Vec3(0.2, 1.9, -0.6)
        scene.lights = [.bulb(at: at, lumens: 800, kelvin: 2700)]
        let one = Self.tone(try DaylightRenderTests.take(scene, samples: 128).image)
        scene.lights = (0..<8).map { _ in .bulb(at: at, lumens: 100, kelvin: 2700) }
        let eight = Self.tone(try DaylightRenderTests.take(scene, samples: 128).image)
        #expect(one > 0.1)
        #expect(abs(one - eight) < 0.02, "\(one) against \(eight)")
    }

    @Test("A wall's edge against another is a clean line, no dashes of its samples' luck")
    func edgesAreClean() throws {
        var scene = DaylightRenderTests.room(16)
        scene.photo = LitPhoto(look: .neutral)
        let size = CGSize(width: 480, height: 270)
        let rough = try DaylightRenderTests.take(scene, samples: 48, size: size)
        let fine = try DaylightRenderTests.take(scene, samples: 256, size: size)
        // Along the back wall's join with the right wall, straight up the
        // picture: how far each pixel is from the finished one.
        let join = try #require(scene.camera.project(Vec3(2, 1.3, -2), in: size))
        let a = Self.greys(rough.image), b = Self.greys(fine.image)
        var worst = 0.0
        for y in 90..<180 { for x in (Int(join.x) - 2)...(Int(join.x) + 2) { worst = max(worst, abs(a[y * 480 + x] - b[y * 480 + x])) } }
        #expect(worst < 0.06, "\(worst)")
    }

    static func greys(_ image: CGImage) -> [Double] {
        let w = image.width, h = image.height
        var bytes = [UInt8](repeating: 0, count: w * h)
        bytes.withUnsafeMutableBytes { raw in
            CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)?
                .draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        return bytes.map { Double($0) / 255 }
    }
}
