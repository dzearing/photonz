import CoreGraphics
import Foundation
import Testing
import PhotonzCore
@testable import PhotonzRender

/// How fast real light renders (`LightTransport`): an editor preview frame of
/// the measured spotlight scene at 1080p, judged beside the machine's own
/// ruler (`MachineSpeed`) rather than against a flat number, and an export
/// frame at full quality, timed and printed.
@Suite("Real light speed", .serialized)
struct LightTransportPerfTests {

    static let hd = CGSize(width: 1920, height: 1080)

    /// The preview's median here was 38 ms of wall time at 1080p on the
    /// machine the baselines are recorded on (2026-12-06), inside the 100 ms
    /// the task asks for; the budget lets it grow 2.5 times before it fails.
    @Test func aPreviewFrameAt1080pStaysInsideItsBudget() throws {
        let lt = try #require(LightTransport())
        let scene = LitStudio.spotScene()
        var failed = false, why = ""
        let median = MachineSpeed.checkInterleaved("Real light preview, 1080p", baselineMS: 38,
                                                   yardstick: .pixelPush, rounds: 5) {
            if lt.render(scene, size: Self.hd, quality: .preview) == nil {
                failed = true
                why = lt.lastFailure ?? "no reason given"
            }
        }
        #expect(!failed, "a preview frame came back empty: \(why)")
        print(String(format: "[light] preview 1080p: median %.1f ms", median))
    }

    /// Smoothing the dome's bounced light (`LightTransport.smoothsBouncedLight`)
    /// is a few passes over the picture: the same cost as leaving it rough,
    /// within a fifth (or 4 ms, for a frame this small). The rough frame is
    /// the ruler, each timed five times turn about and the quickest of each
    /// compared. Moved here from `LightEnvironmentRenderTests` on 2026-12-16,
    /// where it was timed while the rest of the suite held the cores.
    @Test func smoothingTheDomesGrainCostsAboutTheSame() throws {
        let lt = try #require(LightTransport())
        let scene = LightEnvironmentRenderTests.bleedScene(cubeHex: "#8A8A8A")
        let size = LightEnvironmentRenderTests.size
        let q = LightTransport.Quality(samples: 4, airSteps: 8, bounces: 2, samplesPerPass: 4)
        defer { lt.smoothsBouncedLight = true }
        lt.smoothsBouncedLight = false
        _ = lt.render(scene, size: size, quality: q)
        var roughs: [Double] = [], smooths: [Double] = []
        for _ in 0..<MachineSpeed.rounds(5) {
            lt.smoothsBouncedLight = false
            roughs.append(try #require(lt.render(scene, size: size, quality: q)).gpuMS)
            lt.smoothsBouncedLight = true
            smooths.append(try #require(lt.render(scene, size: size, quality: q)).gpuMS)
        }
        let roughMS = roughs.min() ?? 0, smoothMS = smooths.min() ?? 0
        if MachineSpeed.isGating { #expect(smoothMS <= roughMS * 1.2 + 4, "\(roughMS) ms -> \(smoothMS) ms") }
        print(String(format: "[light] dome smoothing: %.1f ms rough, %.1f ms smooth", roughMS, smoothMS))
    }

    /// The material balls (`LitStudio.materialBalls`) in the materials that
    /// cost the most to draw, the canvas's quick look at 1080p: wood works
    /// out its rings four times a point, glass bends every ray. Held to the
    /// spotlight preview's own budget (`natural-materials-glass-metal-plastic-wood-velve`).
    @Test(arguments: [NaturalMaterial.varnishedWood, .clearGlass, .velvet])
    func materialBallsQuickLookStaysInsideThePreviewBudget(_ material: NaturalMaterial) throws {
        let lt = try #require(LightTransport())
        let scene = LitStudio.materialBalls(material.material(tintHex: nil))
        var failed = false
        let median = MachineSpeed.checkInterleaved("Real light material balls (\(material.rawValue)), 1080p",
                                                   baselineMS: 38, yardstick: .pixelPush, rounds: 5) {
            if lt.render(scene, size: Self.hd, quality: .preview) == nil { failed = true }
        }
        #expect(!failed)
        print(String(format: "[light] material balls %@ 1080p: median %.1f ms", material.rawValue, median))
    }

    /// Fur, plush and felt filling the frame (`LitStudio.fibreTrio`) as a
    /// playing canvas traces them: the moving quality at the canvas's own
    /// size (no longer side than 1280), with fewer, longer steps across the
    /// strands. 36 ms median on the baseline machine (2026-12-09), inside
    /// the 83 ms that twelve new pictures a second leaves each one
    /// (`fur-plush-and-felt-soft-surfaces-with-real-fibre`).
    @Test func furPlushAndFeltPlayInsideThePlaybackBudget() throws {
        let lt = try #require(LightTransport())
        let scene = LitStudio.fibreTrio(ball: NaturalMaterial.fur.material(tintHex: nil),
                                        cushion: NaturalMaterial.plush.material(tintHex: nil),
                                        word: NaturalMaterial.felt.material(tintHex: nil))
        var failed = false
        let median = MachineSpeed.checkInterleaved("Real light fur, plush and felt while playing, 1280 by 720",
                                                   baselineMS: 36, yardstick: .pixelPush, rounds: 5) {
            if lt.render(scene, size: CGSize(width: 1280, height: 720), quality: .moving) == nil { failed = true }
        }
        #expect(!failed)
        print(String(format: "[light] fur, plush and felt while playing, 1280 by 720: median %.1f ms", median))
    }

    /// The glass reel's set (a glass block and a ball in dusty air under a
    /// spot) as an export frame at 720p: every sample and bounce, the haze
    /// marched in 16 steps a sample. 262 ms median on the baseline machine
    /// (2026-12-13); at 96 steps a sample it was 499 ms, which this budget
    /// (1.6 times, 427 ms) fails. A lit
    /// glass reel's export is these frames, 900 of them for 30 seconds
    /// (`a-30-second-reel-lit-by-real-light-with-glass-in`).
    @Test func aLitGlassExportFrameAt720pStaysInsideItsBudget() throws {
        let lt = try #require(LightTransport())
        let scene = LitStudio.glassScene(lightX: -0.6)
        var failed = false
        let median = MachineSpeed.checkInterleaved("Real light glass export frame, 720p", baselineMS: 262,
                                                   yardstick: .pixelPush, rounds: 5, tolerance: 1.6) {
            if lt.render(scene, size: CGSize(width: 1280, height: 720), quality: .export) == nil { failed = true }
        }
        #expect(!failed)
        print(String(format: "[light] glass export frame 720p: median %.1f ms", median))
    }

    @Test func anExportFrameIsTimed() throws {
        let lt = try #require(LightTransport())
        let frame = try #require(lt.render(LitStudio.spotScene(), size: Self.hd, quality: .export))
        print(String(format: "[light] export 1080p (%d samples, %d air steps, %d bounces): %.0f ms wall, %.0f ms on the graphics chip",
                     LightTransport.Quality.export.samples, LightTransport.Quality.export.airSteps,
                     LightTransport.Quality.export.bounces, frame.wallMS, frame.gpuMS))
        #expect(frame.image.width == 1920)
    }

    /// A whole document under a real light, as the canvas draws it: the set
    /// and three pieces drawn alone, stood up in the room and traced at the
    /// quick look's size. Each round moves the light a degree and a piece a
    /// point, as a drag does, so nothing is handed back from the last frame
    /// and one piece is drawn again, at 12 samples a pixel. 58 ms median on the baseline machine
    /// (2026-12-06), inside the task's 100 ms for a preview frame at 1080p.
    @Test func aDocumentsQuickLookAt1080pStaysInsideItsBudget() throws {
        var document = RealLightDocumentTests.layout(kind: .spot)
        document.canvasSize = Self.hd
        let renderer = DocumentRenderer()
        let store = ImageStore()
        _ = renderer.render(document, store: store)
        var round = 0.0, failed = false
        let median = MachineSpeed.checkInterleaved("Real light document quick look, 1080p", baselineMS: 58,
                                                   yardstick: .pixelPush, rounds: 5) {
            round += 1
            document.light?.angle = 140 + round
            // A piece moved, as a drag does: it is drawn again, the rest kept.
            document.layers[2].frame.origin.x += 1
            if renderer.render(document, store: store) == nil { failed = true }
        }
        #expect(!failed)
        print(String(format: "[light] document quick look 1080p: median %.1f ms", median))
    }

    /// A film's finished frame; a still's, four times the samples, was 5 s of
    /// the stopwatch run for a number nothing is held to.
    @Test(.filmFrameLight) func aDocumentsFinishedFrameAt1080pIsTimed() throws {
        var document = RealLightDocumentTests.layout(kind: .spot)
        document.canvasSize = Self.hd
        let started = CFAbsoluteTimeGetCurrent()
        let image = try #require(DocumentRenderer(forStills: true).render(document, store: ImageStore()))
        print(String(format: "[light] document finished frame 1080p: %.0f ms", (CFAbsoluteTimeGetCurrent() - started) * 1000))
        #expect(image.width == 1920)
    }

    /// A document holding a 3D model and an extruded headline, as the canvas
    /// draws it while the model is dragged: every round moves the model a
    /// point, so its mesh is placed in the room again and the graphics
    /// chip's search structure rebuilt, and the light a degree. 59 ms median
    /// on the baseline machine (2026-12-06; 139 ms before the placing moved
    /// onto the graphics chip), inside the task's 100 ms.
    @Test func aDocumentWithAModelAndAnExtrudedWordStaysInsideItsBudget() throws {
        let store = ImageStore()
        var document = try LightTransportDumpTests.solidLayout(kind: .spot, angle: 150, store: store)
        document.canvasSize = Self.hd
        let renderer = DocumentRenderer()
        _ = renderer.render(document, store: store)
        let model = try #require(document.layers.firstIndex { $0.isModel })
        var round = 0.0, failed = false
        let median = MachineSpeed.checkInterleaved("Real light document with meshes, 1080p", baselineMS: 60,
                                                   yardstick: .pixelPush, rounds: 5) {
            round += 1
            document.light?.angle = 150 + round
            document.layers[model].frame.origin.x += 1
            if renderer.render(document, store: store) == nil { failed = true }
        }
        #expect(!failed)
        print(String(format: "[light] document with a model and an extruded word, quick look 1080p: median %.1f ms",
                     median))
    }

    /// Glass words under a spot, as the canvas draws them while the light
    /// is turned: the trace plus the photons thrown through the glass for
    /// the light it gathers in its shadow.
    @Test func aDocumentWithGlassWordsStaysInsideItsBudget() throws {
        let store = ImageStore()
        var document = RealLightSolidDocumentTests.glassWords(.glass)
        document.canvasSize = Self.hd
        let renderer = DocumentRenderer()
        _ = renderer.render(document, store: store)
        var round = 0.0, failed = false
        let median = MachineSpeed.checkInterleaved("Real light document with glass, 1080p", baselineMS: 75,
                                                   yardstick: .pixelPush, rounds: 5) {
            round += 1
            document.light?.angle = 210 + round
            if renderer.render(document, store: store) == nil { failed = true }
        }
        #expect(!failed)
        print(String(format: "[light] document with glass words, quick look 1080p: median %.1f ms", median))
    }
    /// The same document with the camera's depth of field on, as the canvas
    /// draws it while the focus is dragged: the trace is kept and only the
    /// softening runs again (`RealLightFocus`), 23 ms median on 2026-12-07;
    /// and while the light is dragged too, so the frame is traced again with
    /// its depth read back every round, as each frame of a lit video is: 77 ms
    /// against the same document's 70 with no focus.
    @Test func aDocumentWithFocusStaysInsideItsBudget() throws {
        var document = RealLightDocumentTests.layout(kind: .spot)
        document.canvasSize = Self.hd
        for index in document.layers.indices.dropFirst() {
            document.layers[index].turn3D = LayerTurn3D(depth: Double(index) * 60)
        }
        document.camera = SceneCamera(focus: CameraFocus(depth: 60, amount: 8))
        let renderer = DocumentRenderer()
        let store = ImageStore()
        _ = renderer.render(document, store: store)
        var round = 0.0, failed = false
        let median = MachineSpeed.checkInterleaved("Real light document, focus pulled, 1080p", baselineMS: 25,
                                                   yardstick: .pixelPush, rounds: 5) {
            round += 1
            document.camera?.focus?.depth = 60 + round
            if renderer.render(document, store: store) == nil { failed = true }
        }
        // And with the light moving too, so every frame is traced again with
        // its depth, as a frame of a lit video under focus is.
        let traced = MachineSpeed.checkInterleaved("Real light document with focus, traced, 1080p", baselineMS: 80,
                                                   yardstick: .pixelPush, rounds: 5) {
            round += 1
            document.light?.angle = 140 + round
            document.camera?.focus?.depth = 60 + round
            if renderer.render(document, store: store) == nil { failed = true }
        }
        #expect(!failed)
        print(String(format: "[light] document with focus, quick look 1080p: focus pulled %.1f ms, traced again %.1f ms",
                     median, traced))
    }
}
