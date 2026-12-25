import CoreGraphics
import Foundation
import PhotonzCore
import PhotonzRender
import Testing

/// What the scene light costs (`photonz-renders-a-lit-scene-one-light-real-
/// shado`, PERF): a 1080p frame of twelve pieces pulled apart into four
/// depths, every one throwing its shadow on the ones behind it, with the
/// camera moving so every frame is drawn whole. Playback has to keep 30 fps,
/// and the canvas wants 60.
@Suite("Scene light: a lit 1080p frame of twelve pieces draws inside a frame", .serialized)
struct SceneLightPerfTests {

    static let canvas = CGSize(width: 1920, height: 1080)

    /// Twelve pieces: a full-frame set, a window, and ten cards and words in
    /// front of it, at four depths, under the standard light.
    static func scene(store: ImageStore) throws -> PhotonzDocument {
        var layers: [Layer] = []
        let ground = try #require(Space3DPerfTests.picture(canvas, seed: 3))
        layers.append(Layer(name: "Set", content: .image(store.register(ground)),
                            frame: CGRect(origin: .zero, size: canvas)))
        let window = try #require(Space3DPerfTests.picture(CGSize(width: 1200, height: 760), seed: 17))
        var shot = Layer(name: "Window", content: .image(store.register(window)),
                         frame: CGRect(x: 360, y: 160, width: 1200, height: 760))
        shot.turn3D = LayerTurn3D(rotationY: -12, depth: 40)
        layers.append(shot)
        for i in 0..<8 {
            var card = Layer(name: "Card \(i)", content: .annotation(AnnotationContent(
                shape: .rectangle, strokeWidth: 0, colorHex: "#FFFFFF", start: .zero,
                end: CGPoint(x: 260, y: 140), fillColorHex: "#F4F0FF")),
                frame: CGRect(x: 300 + (i % 4) * 340, y: 240 + (i / 4) * 360, width: 260, height: 140))
            card.style.cornerRadii = CornerRadii(18)
            card.turn3D = LayerTurn3D(depth: [80, 140, 220][i % 3])
            layers.append(card)
        }
        for i in 0..<2 {
            var title = Layer(name: "Words \(i)",
                              content: .text(TextContent(string: "Ship it faster.", fontSize: 72,
                                                         colorHex: "#1A1033")),
                              frame: CGRect(x: 400 + i * 600, y: 900, width: 640, height: 100))
            title.turn3D = LayerTurn3D(depth: 160)
            layers.append(title)
        }
        var document = PhotonzDocument(canvasSize: canvas, layers: layers)
        document.light = SceneLight()
        return document
    }

    @Test("1080p, twelve pieces at four depths, lit, camera moving: a frame inside the playback budget")
    func litFrameIsInsideAFrame() throws {
        let store = ImageStore()
        let base = try Self.scene(store: store)
        func at(_ step: Int, lit: Bool = true) -> PhotonzDocument {
            var document = base
            if !lit { document.light = nil }
            document.camera = SceneCamera(depth: Double(step), x: Double(step) * 2)
            return document
        }
        let renderer = MachineSpeed.timedRenderer()
        _ = renderer.renderInteractive(at(0), store: store)
        _ = renderer.renderInteractive(at(1), store: store)
        let frames = (1...31).map { at($0) }
        // Calibration machine, 2026-12-03: 16.7 to 17.5ms lit, 5.0ms unlit (30ms before the light worked at half size and cut once per depth).
        let median = MachineSpeed.checkFrames("Lit 1080p frame, 12 pieces at 4 depths", baselineMS: 17,
                                              frames: 30) { step in
            _ = renderer.renderInteractive(frames[step], store: store)
        }
        // The same frames unlit, for the cost of the light alone.
        let unlitFrames = (1...31).map { at($0, lit: false) }
        _ = renderer.renderInteractive(unlitFrames[0], store: store)
        var unlit: [Double] = []
        for step in 1...MachineSpeed.rounds(30) {
            let began = ContinuousClock.now
            _ = renderer.renderInteractive(unlitFrames[step], store: store)
            let took = ContinuousClock.now - began
            unlit.append(Double(took.components.seconds) * 1000 + Double(took.components.attoseconds) / 1e15)
        }
        unlit.sort()
        print(String(format: "[perf] lit scene, 1920x1080, 12 pieces at 4 depths, camera moving: "
                     + "median %.1fms lit over 30 frames; the same frames unlit: median %.1fms",
                     median, unlit[unlit.count / 2]))
    }

    @Test("The same frame with its eight cards and two words lit as solids (Material) stays inside the playback budget")
    func solidsAreInsideAFrame() throws {
        let store = ImageStore()
        var base = try Self.scene(store: store)
        for index in base.layers.indices where base.layers[index].name.hasPrefix("Card") || base.layers[index].name.hasPrefix("Words") {
            base.layers[index].style.effects.append(.material(MaterialEffect(finish: index % 2 == 0 ? .glossy : .frosted)))
        }
        func at(_ step: Int) -> PhotonzDocument {
            var document = base
            document.camera = SceneCamera(depth: Double(step), x: Double(step) * 2)
            return document
        }
        let renderer = MachineSpeed.timedRenderer()
        _ = renderer.renderInteractive(at(0), store: store)
        _ = renderer.renderInteractive(at(1), store: store)
        let frames = (1...31).map { at($0) }
        // Calibration machine, 2026-12-03: 17.5ms, against 16.6ms for the same lit frame with no solids: ten materials cost about a millisecond.
        let median = MachineSpeed.checkFrames("Lit 1080p frame, 10 of 12 pieces as solids", baselineMS: 18,
                                              frames: 30) { step in
            _ = renderer.renderInteractive(frames[step], store: store)
        }
        print(String(format: "[perf] lit scene with ten solids, 1920x1080, camera moving: median %.1fms", median))
    }

    @Test("The same lit frame with its set dressed in light (window, shimmer, bounce, haze) keeps 30 fps")
    func dressedSetIsInsideAFrame() throws {
        let store = ImageStore()
        var base = try Self.scene(store: store)
        base.light = SceneLight(window: 0.6, shimmer: 0.5, bounce: 0.5, haze: 0.4)
        base.durationMS = 4000
        func at(_ step: Int) -> PhotonzDocument {
            var document = base
            document.camera = SceneCamera(depth: Double(step), x: Double(step) * 2)
            document.light = base.light?.shown(atMS: step * 33, cycleMS: 4000)
            return document
        }
        let renderer = MachineSpeed.timedRenderer()
        _ = renderer.renderInteractive(at(0), store: store)
        _ = renderer.renderInteractive(at(1), store: store)
        let frames = (1...31).map { at($0) }
        // Calibration machine, 2026-12-04: 21.3 to 23.1ms, beside 19.1ms for the same lit frame undressed: the four effects cost 2 to 4ms.
        let median = MachineSpeed.checkFrames("Lit 1080p frame, 12 pieces, set dressed with light", baselineMS: 22,
                                              frames: 30) { step in
            _ = renderer.renderInteractive(frames[step], store: store)
        }
        print(String(format: "[perf] lit scene dressed with light, 1920x1080, camera and clock moving: median %.1fms", median))
    }

    @Test("The same lit frame with light shafts streaming through the pieces keeps 30 fps")
    func shaftsAreInsideAFrame() throws {
        let store = ImageStore()
        var base = try Self.scene(store: store)
        base.light = SceneLight(shafts: 0.6)
        base.durationMS = 4000
        func at(_ step: Int) -> PhotonzDocument {
            var document = base
            document.camera = SceneCamera(depth: Double(step), x: Double(step) * 2)
            document.light = base.light?.shown(atMS: step * 33, cycleMS: 4000)
            return document
        }
        let renderer = MachineSpeed.timedRenderer()
        _ = renderer.renderInteractive(at(0), store: store)
        _ = renderer.renderInteractive(at(1), store: store)
        let frames = (1...31).map { at($0) }
        // Calibration machine, 2026-12-06: 20.7ms with shafts, beside 19.4ms for the same lit frame without: the shafts cost about 1.3ms.
        let median = MachineSpeed.checkFrames("Lit 1080p frame, 12 pieces, light shafts", baselineMS: 22,
                                              frames: 30) { step in
            _ = renderer.renderInteractive(frames[step], store: store)
        }
        print(String(format: "[perf] lit scene with light shafts, 1920x1080, camera and clock moving: median %.1fms", median))
        // The 30 fps promise is the baseline: 22ms on the calibration machine, under a 33ms frame, scaled to
        // whatever machine runs it by the ruler. A flat `median < 33` here held a cloud runner to this Mac's
        // clock and failed main at 97.8ms on 2026-12-06 while the ruler passed it.
    }

    @Test("The same lit frame with shafts, bloom and halation keeps 30 fps")
    func lensGlowIsInsideAFrame() throws {
        let store = ImageStore()
        var base = try Self.scene(store: store)
        base.light = SceneLight(shafts: 0.6)
        base.durationMS = 4000
        func at(_ step: Int) -> PhotonzDocument {
            var document = base
            document.camera = SceneCamera(depth: Double(step), x: Double(step) * 2, bloom: 40, halation: 30)
            document.light = base.light?.shown(atMS: step * 33, cycleMS: 4000)
            return document
        }
        let renderer = MachineSpeed.timedRenderer()
        _ = renderer.renderInteractive(at(0), store: store)
        _ = renderer.renderInteractive(at(1), store: store)
        let frames = (1...31).map { at($0) }
        // Calibration machine, 2026-12-06: see the commit for the median beside shaftsAreInsideAFrame's.
        let median = MachineSpeed.checkFrames("Lit 1080p frame, 12 pieces, shafts, bloom and halation", baselineMS: 24,
                                              frames: 30) { step in
            _ = renderer.renderInteractive(frames[step], store: store)
        }
        print(String(format: "[perf] lit scene with shafts, bloom and halation, 1920x1080, camera and clock moving: median %.1fms", median))
        // As above: the 30 fps promise is the 24ms baseline, judged against the ruler, never a flat 33ms.
    }
}
