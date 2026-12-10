import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
import PhotonzCore
@testable import PhotonzRender

/// Writes the real-light scenes out as pictures and reels, for looking at.
/// Off unless `PHOTONZ_LIGHT_DUMP` names a folder; `PHOTONZ_LIGHT_REEL=1`
/// also renders the reels' frames (minutes, at export quality).
@Suite("Real light pictures", .serialized,
       .enabled(if: ProcessInfo.processInfo.environment["PHOTONZ_LIGHT_DUMP"] != nil))
struct LightTransportDumpTests {

    static var folder: URL {
        URL(fileURLWithPath: ProcessInfo.processInfo.environment["PHOTONZ_LIGHT_DUMP"] ?? NSTemporaryDirectory())
    }
    static var only: String? { ProcessInfo.processInfo.environment["PHOTONZ_LIGHT_ONLY"] }

    static func write(_ image: CGImage, _ name: String) {
        let url = folder.appendingPathComponent(name)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { return }
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationFinalize(dest)
    }

    static func appPicture() -> CGImage? {
        let path = ProcessInfo.processInfo.environment["PHOTONZ_LIGHT_PICTURE"] ?? ""
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    static func quality() -> LightTransport.Quality {
        switch ProcessInfo.processInfo.environment["PHOTONZ_LIGHT_Q"] {
        case "export": .export
        case "still": .still
        case "mid": LightTransport.Quality(samples: 12, airSteps: 64, bounces: 2, samplesPerPass: 4)
        case let s? where Int(s) != nil: LightTransport.Quality(samples: Int(s) ?? 48, airSteps: 96, bounces: 2, samplesPerPass: 4)
        default: .preview
        }
    }

    /// Documents with a real scene light: the measured test document in
    /// each kind, and a small layout of words, a card and a shape.
    @Test func documents() throws {
        let store = ImageStore()
        func save(_ document: PhotonzDocument, _ name: String, finished: Bool = true) {
            let renderer = DocumentRenderer(forStills: finished)
            if let image = renderer.render(document, store: store) { Self.write(image, "doc-\(name).png") }
        }
        for kind in LitLight.Kind.allCases {
            save(RealLightDocumentTests.document(kind: kind), "card-\(kind.rawValue)")
        }
        save(RealLightDocumentTests.document(), "card-spot-quick", finished: false)
        save(RealLightDocumentTests.document(piece: nil, haze: 1), "bare-haze-1")
        save(RealLightDocumentTests.document(piece: nil, haze: 0), "bare-haze-0")
        save(RealLightDocumentTests.document(kind: nil), "card-painted")
        let started = CFAbsoluteTimeGetCurrent()
        save(RealLightSolidDocumentTests.glassWords(.glass), "glass-words-quick", finished: false)
        print(String(format: "[light] glass words, canvas look: %.0f ms (first, with the mesh built)",
                     (CFAbsoluteTimeGetCurrent() - started) * 1000))
        save(RealLightSolidDocumentTests.glassWords(.glass), "glass-words")
        for kind in LitLight.Kind.allCases {
            save(RealLightDocumentTests.layout(kind: kind), "layout-\(kind.rawValue)")
        }
        save(RealLightDocumentTests.layout(kind: .spot), "layout-spot-quick", finished: false)
    }

    @Test func stills() throws {
        let lt = try #require(LightTransport())
        let size = CGSize(width: 1280, height: 720)
        let q = Self.quality()
        var shots: [(String, LitScene)] = [
            ("spot", LitStudio.spotScene()),
            ("shadow", LitStudio.shadowScene(lightX: -1.5)),
            ("bevel", LitStudio.bevelScene(bulbX: Double(ProcessInfo.processInfo.environment["PHOTONZ_LIGHT_BULB"] ?? "") ?? -0.6)),
            ("word", LitStudio.wordScene(bulbX: -0.8)),
            ("window", LitStudio.windowScene(sunFrom: Vec3(-0.78, 0.2, 0.6))),
            ("pane", LitStudio.paneScene()),
            ("pane-flat", LitStudio.paneScene(tilt: 0)),
            ("ball", LitStudio.ballScene()),
            ("ball-near", LitStudio.ballScene(lightX: -1.6)),
            ("glass", LitStudio.glassScene(lightX: -2.0)),
        ]
        if let only = Self.only { shots = shots.filter { $0.0 == only } }
        var pictures: [String: CGImage] = [:]
        if let app = Self.appPicture() { pictures["app"] = app }
        for (name, scene) in shots {
            let frame = try #require(lt.render(scene, size: size, quality: q, pictures: pictures))
            print("[light] \(name): gpu \(Int(frame.gpuMS)) ms, wall \(Int(frame.wallMS)) ms")
            Self.write(frame.image, "\(name).png")
        }
    }

    /// Every real material on the material balls (`LitStudio.materialBalls`),
    /// `materials/<name>.png`, at export quality unless `PHOTONZ_LIGHT_Q`
    /// says otherwise; `PHOTONZ_LIGHT_ONLY` picks one.
    @Test func materials() throws {
        let lt = try #require(LightTransport())
        let size = CGSize(width: 960, height: 640)
        let q = ProcessInfo.processInfo.environment["PHOTONZ_LIGHT_Q"] == nil ? LightTransport.Quality.export
            : Self.quality()
        for material in NaturalMaterial.allCases where Self.only == nil || Self.only == material.rawValue {
            var made = material.material(tintHex: nil)
            // `PHOTONZ_LIGHT_PLAIN=1`: the same colour and polish with no
            // layers, to tell what the layers add.
            if ProcessInfo.processInfo.environment["PHOTONZ_LIGHT_PLAIN"] == "1" { made.surface = nil }
            var scene = LitStudio.materialBalls(made)
            // `PHOTONZ_LIGHT_ENV=studio` (or overcast, sunset, window): the
            // balls inside that room, so a mirror has something to mirror.
            if let env = ProcessInfo.processInfo.environment["PHOTONZ_LIGHT_ENV"],
               let kind = LitEnvironment.Kind(named: env) { scene.environment = LitEnvironment(kind) }
            let frame = try #require(lt.render(scene, size: size, quality: q))
            print("[light] \(material.rawValue): gpu \(Int(frame.gpuMS)) ms, wall \(Int(frame.wallMS)) ms")
            Self.write(frame.image, "materials/\(material.rawValue).png")
        }
    }

    /// The light all round (`LitEnvironment`): the measuring scenes and the
    /// material balls under each built-in dome, `environment/<name>.png`,
    /// with the plain soft box beside them for before and after.
    /// `PHOTONZ_LIGHT_ONLY` picks one picture by name.
    @Test func environments() throws {
        let lt = try #require(LightTransport())
        let size = CGSize(width: 960, height: 640)
        let q = ProcessInfo.processInfo.environment["PHOTONZ_LIGHT_Q"] == nil ? LightTransport.Quality.still
            : Self.quality()
        var shots: [(String, LitScene)] = [
            ("bleed", LightEnvironmentRenderTests.bleedScene()),
            ("contact-overcast", LightEnvironmentRenderTests.contactScene(LitEnvironment(.overcast))),
            ("contact-ambient", LightEnvironmentRenderTests.contactScene(nil)),
        ]
        let materials: [NaturalMaterial] = [.polishedSteel, .ceramic, .varnishedWood, .velvet]
        for material in materials {
            let made = material.material(tintHex: nil)
            shots.append(("balls-\(material.rawValue)-before", LitStudio.materialBalls(made)))
            for kind in LitEnvironment.Kind.procedural {
                var scene = LitStudio.materialBalls(made)
                scene.environment = LitEnvironment(kind)
                shots.append(("balls-\(material.rawValue)-\(kind.rawValue)", scene))
            }
        }
        if let only = Self.only { shots = shots.filter { $0.0 == only } }
        for (name, scene) in shots {
            let frame = try #require(lt.render(scene, size: size, quality: q))
            print("[light] \(name): gpu \(Int(frame.gpuMS)) ms, wall \(Int(frame.wallMS)) ms")
            Self.write(frame.image, "environment/\(name).png")
        }
    }

    /// A five second orbit of the camera round the material balls under each
    /// dome, `environment-orbit/<dome>/f0000.png`, 30 frames a second.
    /// `PHOTONZ_LIGHT_ONLY` picks one dome, `PHOTONZ_LIGHT_MATERIAL` the
    /// material (polished steel unless said).
    @Test(.enabled(if: ProcessInfo.processInfo.environment["PHOTONZ_LIGHT_REEL"] == "1"))
    func environmentOrbits() throws {
        let lt = try #require(LightTransport())
        let size = CGSize(width: 960, height: 540)
        let q = LightTransport.Quality(samples: 32, airSteps: 16, bounces: 3, samplesPerPass: 8)
        let material = NaturalMaterial(rawValue: ProcessInfo.processInfo.environment["PHOTONZ_LIGHT_MATERIAL"] ?? "")
            ?? .polishedSteel
        let frames = 150
        for kind in LitEnvironment.Kind.procedural where Self.only == nil || Self.only == kind.rawValue {
            for i in 0..<frames {
                var scene = LitStudio.materialBalls(material.material(tintHex: nil))
                scene.environment = LitEnvironment(kind)
                // Half way round and back is too much: a 70 degree swing.
                let a = (-35 + 70 * Self.ease(Double(i) / Double(frames - 1))) * .pi / 180
                let target = scene.camera.target
                let from = scene.camera.position - target
                let r = (from.x * from.x + from.z * from.z).squareRoot()
                scene.camera.position = target + Vec3(r * sin(a), from.y, r * cos(a))
                let frame = try #require(lt.render(scene, size: size, quality: q))
                Self.write(frame.image, "environment-orbit/\(kind.rawValue)/f\(String(format: "%04d", i)).png")
            }
            print("[light] orbit \(kind.rawValue) done")
        }
    }

    static func ease(_ t: Double) -> Double { t * t * (3 - 2 * t) }

    /// The three reels, frame by frame, into `<folder>/<reel>/f0000.png`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["PHOTONZ_LIGHT_REEL"] == "1"))
    func reels() throws {
        let lt = try #require(LightTransport())
        let size = CGSize(width: 1280, height: 720)
        let q = LightTransport.Quality(samples: 32, airSteps: 80, bounces: 2, samplesPerPass: 8)
        let fps = 30.0, frames = 150
        var pictures: [String: CGImage] = [:]
        if let app = Self.appPicture() { pictures["app"] = app }
        let reels: [(String, (Int) -> LitScene)] = [
            ("spot-sweep", { i in
                let t = Self.ease(Double(i) / Double(frames - 1))
                let position = LitStudio.spotPosition + Vec3(-0.9 + 1.6 * t, 0.25 * sin(t * .pi), 0)
                let aim = LitStudio.spotAim + Vec3(-2.6 + 3.6 * t, 0, 0)
                return LitStudio.spotScene(light: LitStudio.spot(position: position, aim: aim), seconds: Double(i) / fps)
            }),
            ("bulb-word", { i in
                let t = Self.ease(Double(i) / Double(frames - 1))
                return LitStudio.wordScene(bulbX: -2.4 + 4.8 * t, seconds: Double(i) / fps)
            }),
            ("glass-sweep", { i in
                let t = Self.ease(Double(i) / Double(frames - 1))
                return LitStudio.glassScene(lightX: -2.6 + 1.5 * t, lightZ: 1.1 - 0.9 * t, seconds: Double(i) / fps)
            }),
            ("window-sun", { i in
                let t = Self.ease(Double(i) / Double(frames - 1))
                let from = Vec3(-0.84 + 0.12 * t, 0.27 - 0.1 * t, 0.42 + 0.3 * t)
                return LitStudio.windowScene(sunFrom: from, seconds: Double(i) / fps)
            }),
        ]
        let only = ProcessInfo.processInfo.environment["PHOTONZ_LIGHT_REEL_ONLY"]
        for (name, make) in reels where only == nil || only == name {
            var total = 0.0
            for i in 0..<frames {
                let frame = try #require(lt.render(make(i), size: size, quality: q, pictures: pictures))
                total += frame.wallMS
                Self.write(frame.image, "\(name)/f\(String(format: "%04d", i)).png")
            }
            print(String(format: "[light] reel %@: %d frames, %.0f ms a frame", name, frames, total / Double(frames)))
        }
    }

    /// A document under a real spotlight sweeping from the top left to the
    /// top right, rendered as an export renders it (every sample), the dust
    /// drifting on the document's clock: `<folder>/document-spot-sweep/`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["PHOTONZ_LIGHT_DOC_REEL"] == "1"))
    func documentReel() throws {
        let frames = 150, fps = 30.0
        let renderer = DocumentRenderer(forStills: true)
        let store = ImageStore()
        var total = 0.0
        for i in 0..<frames {
            let t = Self.ease(Double(i) / Double(frames - 1))
            var document = RealLightDocumentTests.layout(kind: .spot, angle: 165 - 130 * t, altitude: 38)
            document.light?.clockMS = Int(Double(i) / fps * 1000)
            let started = CFAbsoluteTimeGetCurrent()
            let image = try #require(renderer.render(document, store: store))
            total += (CFAbsoluteTimeGetCurrent() - started) * 1000
            Self.write(image, "document-spot-sweep/f\(String(format: "%04d", i)).png")
        }
        print(String(format: "[light] document reel: %d frames, %.0f ms a frame", frames, total / Double(frames)))
    }

    // MARK: Models and extruded words as meshes

    /// A layout with a laptop model (the walks' own fixture) and an extruded
    /// headline on a dark set, lit by a real light of `kind` from `angle`.
    static func solidLayout(kind: LitLight.Kind, angle: Double, altitude: Double = 32,
                            store: ImageStore) throws -> PhotonzDocument {
        let here = URL(fileURLWithPath: #filePath)
        let file = here.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Scripts/playtest/fixtures/models/plain-laptop.usdz")
        let imported = try #require(ModelRenderer.importFile(at: file))
        let ref = ModelRef(fileExtension: imported.fileExtension)
        store.register(model: imported.data, as: ref)
        let poster = store.register(ModelRenderTests.solid(8, 8, red: 0.5, green: 0.5, blue: 0.5))
        var laptop = Layer.model(ModelContent(asset: ref, materials: imported.materials), poster: poster,
                                 name: "Laptop", frame: CGRect(x: 600, y: 250, width: 560, height: 380))
        laptop.turn3D = LayerTurn3D(rotationX: 12, rotationY: -28)
        var words = Layer(name: "Words", content: .text(TextContent(string: "Real light", fontSize: 130,
                                                                     colorHex: "#E9DCC4")),
                          frame: CGRect(x: 90, y: 90, width: 640, height: 170))
        words.extrusion = Extrusion(depth: 46, bevel: 9, finish: .gloss, edge: .round)
        var document = PhotonzDocument(canvasSize: CGSize(width: 1280, height: 720))
        document.layers = [RealLightDocumentTests.rect(CGRect(x: 0, y: 0, width: 1280, height: 720),
                                                       fill: "#34302B", name: "Set"), words, laptop]
        document.turnLight(on: true)
        document.light?.angle = angle
        document.light?.altitude = altitude
        document.light?.softness = 0.25
        document.setLightKind(kind)
        document.light?.dust = 0.3
        return document
    }

    @Test func solids() throws {
        let store = ImageStore()
        for kind in LitLight.Kind.allCases {
            let document = try Self.solidLayout(kind: kind, angle: 150, store: store)
            let renderer = DocumentRenderer(forStills: true)
            if let image = renderer.render(document, store: store) { Self.write(image, "solid-\(kind.rawValue).png") }
        }
        let quick = DocumentRenderer(forStills: false)
        if let image = quick.render(try Self.solidLayout(kind: .spot, angle: 150, store: store), store: store) {
            Self.write(image, "solid-spot-quick.png")
        }
    }

    /// The layout as a bulb travels from the left over to the right:
    /// `<folder>/solid-bulb-sweep/`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["PHOTONZ_LIGHT_SOLID_REEL"] == "1"))
    func solidReel() throws {
        let frames = 150, fps = 30.0
        let renderer = DocumentRenderer(forStills: true)
        let store = ImageStore()
        var total = 0.0
        for i in 0..<frames {
            let t = Self.ease(Double(i) / Double(frames - 1))
            var document = try Self.solidLayout(kind: .omni, angle: 200 - 220 * t, altitude: 30, store: store)
            document.light?.clockMS = Int(Double(i) / fps * 1000)
            let started = CFAbsoluteTimeGetCurrent()
            let image = try #require(renderer.render(document, store: store))
            total += (CFAbsoluteTimeGetCurrent() - started) * 1000
            Self.write(image, "solid-bulb-sweep/f\(String(format: "%04d", i)).png")
        }
        print(String(format: "[light] solid reel: %d frames, %.0f ms a frame", frames, total / Double(frames)))
    }
}
