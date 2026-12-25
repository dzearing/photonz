import CoreGraphics
import Foundation
import PhotonzCore
import PhotonzRender
import SceneKit
import Testing

/// What a 3D model costs on the composite path (`3d-models-as-layers-a-real-
/// object-in-the-scene-l`, PERF): the lit 1080p frame of twelve pieces with
/// one textured model of about 100,000 triangles turning in front of it, the
/// camera moving so every frame is drawn whole. Playback keeps 30 fps.
@Suite("Model layers: a 1080p frame with a turning model draws inside a frame", .serialized)
struct ModelPerfTests {

    /// A sphere of about 100,000 triangles wearing a 1024 x 1024 picture.
    static func heavyModel() throws -> Data {
        let sphere = SCNSphere(radius: 1)
        sphere.segmentCount = 224
        let material = SCNMaterial()
        material.name = "Skin"
        material.lightingModel = .physicallyBased
        material.diffuse.contents = try #require(Space3DPerfTests.picture(CGSize(width: 1024, height: 1024), seed: 9))
        material.roughness.contents = 0.4
        sphere.materials = [material]
        let scene = SCNScene()
        scene.rootNode.addChildNode(SCNNode(geometry: sphere))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("heavy-\(UUID().uuidString).usdz")
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(scene.write(to: url, options: nil, delegate: nil, progressHandler: nil))
        return try Data(contentsOf: url)
    }

    @Test("1080p, twelve lit pieces and a 100k-triangle textured model turning, camera moving: inside the playback budget")
    func modelFrameIsInsideAFrame() throws {
        let store = ImageStore()
        var base = try SceneLightPerfTests.scene(store: store)
        let asset = ModelRef(fileExtension: "usdz")
        store.register(model: try Self.heavyModel(), as: asset)
        let poster = store.register(try #require(Space3DPerfTests.picture(CGSize(width: 8, height: 8), seed: 1)))
        let model = Layer.model(ModelContent(asset: asset, materials: ["Skin"]), poster: poster, name: "Model",
                                frame: CGRect(x: 760, y: 340, width: 400, height: 400))
        base.layers.append(model)
        func at(_ step: Int, withModel: Bool = true) -> PhotonzDocument {
            var document = base
            if !withModel { document.layers.removeLast() }
            document.camera = SceneCamera(depth: Double(step), x: Double(step) * 2)
            if withModel, let index = document.layers.indices.last {
                document.layers[index].turn3D = LayerTurn3D(rotationX: 10, rotationY: Double(step) * 3, depth: 120)
            }
            return document
        }
        let renderer = MachineSpeed.timedRenderer()
        _ = renderer.renderInteractive(at(0), store: store)
        _ = renderer.renderInteractive(at(1), store: store)
        let frames = (1...31).map { at($0) }
        // This Mac, 2026-12-03: 24.0ms with the model against 19.2ms for the same lit frames without it (the ruler put the pair at 40ms on the calibration clock).
        let median = MachineSpeed.checkFrames("Lit 1080p frame, 12 pieces and a turning 100k-triangle model",
                                              baselineMS: 24, frames: 30) { step in
            _ = renderer.renderInteractive(frames[step], store: store)
        }
        let without = (1...31).map { at($0, withModel: false) }
        _ = renderer.renderInteractive(without[0], store: store)
        var plain: [Double] = []
        for step in 1...MachineSpeed.rounds(30) {
            let began = ContinuousClock.now
            _ = renderer.renderInteractive(without[step], store: store)
            let took = ContinuousClock.now - began
            plain.append(Double(took.components.seconds) * 1000 + Double(took.components.attoseconds) / 1e15)
        }
        plain.sort()
        print(String(format: "[perf] model layer, 1920x1080, 12 lit pieces + a 100k-triangle textured model turning, "
                     + "camera moving: median %.1fms; the same frames without the model: median %.1fms",
                     median, plain[plain.count / 2]))
    }
}

/// What an extruded headline costs on the composite path (pass 2): the same
/// lit 1080p frame with a 1000 point wide headline extruded and turning, the
/// camera moving. Its block is built once; every frame draws it.
@Suite("Extruded words: a 1080p frame with a turning solid headline draws inside a frame", .serialized)
struct SolidPerfTests {

    @Test("1080p, twelve lit pieces and an extruded headline turning, camera moving: inside the playback budget")
    func solidFrameIsInsideAFrame() throws {
        let store = ImageStore()
        var base = try SceneLightPerfTests.scene(store: store)
        var text = TextContent(string: "Launch day", fontSize: 180)
        text.colorHex = "#FF8A3D"
        var words = Layer(name: "Headline", content: .text(text), frame: CGRect(x: 460, y: 380, width: 1000, height: 240))
        words.extrusion = Extrusion(depth: 70, bevel: 6, finish: .gloss)
        base.layers.append(words)
        func at(_ step: Int, withWords: Bool = true) -> PhotonzDocument {
            var document = base
            if !withWords { document.layers.removeLast() }
            document.camera = SceneCamera(depth: Double(step), x: Double(step) * 2)
            if withWords, let index = document.layers.indices.last {
                document.layers[index].turn3D = LayerTurn3D(rotationX: 10, rotationY: -20 + Double(step), depth: 120)
            }
            return document
        }
        let renderer = MachineSpeed.timedRenderer()
        let built = ContinuousClock.now
        _ = renderer.renderInteractive(at(0), store: store)
        let firstTook = ContinuousClock.now - built
        _ = renderer.renderInteractive(at(1), store: store)
        let frames = (1...31).map { at($0) }
        // This Mac, 2026-12-03: see the [perf] line; the block is traced and built once, then drawn.
        let median = MachineSpeed.checkFrames("Lit 1080p frame, 12 pieces and a turning extruded headline",
                                              baselineMS: 24, frames: 30) { step in
            _ = renderer.renderInteractive(frames[step], store: store)
        }
        let without = (1...31).map { at($0, withWords: false) }
        _ = renderer.renderInteractive(without[0], store: store)
        var plain: [Double] = []
        for step in 1...MachineSpeed.rounds(30) {
            let began = ContinuousClock.now
            _ = renderer.renderInteractive(without[step], store: store)
            let took = ContinuousClock.now - began
            plain.append(Double(took.components.seconds) * 1000 + Double(took.components.attoseconds) / 1e15)
        }
        plain.sort()
        let first = Double(firstTook.components.seconds) * 1000 + Double(firstTook.components.attoseconds) / 1e15
        print(String(format: "[perf] extruded headline, 1920x1080, 12 lit pieces + a 1000pt headline extruded 70pt "
                     + "turning, camera moving: median %.1fms; without it: median %.1fms; first frame (trace and "
                     + "build the block, shaders) %.0fms", median, plain[plain.count / 2], first))
    }
}
