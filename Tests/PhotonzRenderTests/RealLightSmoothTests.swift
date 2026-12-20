import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
import PhotonzCore
@testable import PhotonzRender

/// Rendered light is smooth: a modelled car on a dark glossy cyc under a
/// soft box and a studio came out covered in static (the user, 2026-12-17,
/// on the sports car reel's draft at 44 s: "the ground appears to have
/// serious static"). Measured on that frame (`queue/audits/2026-12-17-
/// rendered-light-is-smooth.json`), every speck was in the light the tracer
/// never smoothed: the floor's sharp reflection of the studio's small bright
/// boxes, the cyc's glossy reflection of the key light, and the view bent
/// through a thick glass canopy. These tests are that set, small: the same
/// light, the same floor, a glossy body and a glass dome on it.
@Suite("Real light is smooth", .serialized)
struct RealLightSmoothTests {
    static let canvas = CGSize(width: 960, height: 540)

    /// The sports car reel's light, as its document holds it.
    static let carLight = #"""
    {"altitude":62,"angle":105,"dust":0,"environment":{"intensity":0.45,"kind":"studio","turn":0},
     "floor":{"colorHex":"#0E0F12","gloss":0.85,"sweep":0.3},"real":"area",
     "rim":{"altitude":35,"angle":300,"colorHex":"#DCE6FF","strength":0.45},
     "shadowColorHex":"#07080A","softness":0.9,"strength":0.55}
    """#

    static func set(floorColor: String = "#0E0F12", gloss: Double = 0.85, floorMaterial: NaturalMaterial? = nil,
                    store: ImageStore) throws -> PhotonzDocument {
        var document = PhotonzDocument(canvasSize: canvas)
        let body = try SolidPrimitiveRenderTests.layer(
            SolidPrimitive(kind: .box, colorHex: "#1E4A66", depth: 0.5, roundness: 0.6, height: 0.32),
            frame: CGRect(x: 230, y: 250, width: 500, height: 160), material: .glossyPlastic, store: store,
            name: "Body")
        let dome = try SolidPrimitiveRenderTests.layer(
            SolidPrimitive(kind: .sphere, colorHex: "#EEF2F6"),
            frame: CGRect(x: 370, y: 150, width: 220, height: 220), material: .clearGlass, store: store,
            name: "Dome")
        document.layers = [RealLightDocumentTests.rect(CGRect(origin: .zero, size: canvas), fill: floorColor,
                                                       name: "Cyc"), body, dome]
        document.light = try JSONDecoder().decode(SceneLight.self, from: Data(carLight.utf8))
        document.setFloor { $0.colorHex = floorColor; $0.gloss = gloss }
        if let floorMaterial { document.setFloor { $0.material = floorMaterial } }
        return document
    }

    /// A draft (the canvas's look, what a draft export writes) or a finished
    /// frame of a video.
    static func render(_ document: PhotonzDocument, store: ImageStore, finished: Bool) throws -> CGImage {
        let renderer = DocumentRenderer()
        renderer.finishesRealLight = finished
        return try #require(renderer.render(document, store: store))
    }

    static func dump(_ image: CGImage, _ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["PHOTONZ_LIGHT_DUMP"] else { return }
        let url = URL(fileURLWithPath: folder).appendingPathComponent(name + ".png")
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { return }
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationFinalize(dest)
    }

    /// Flat floor and wall, where the bar is both: few specks and little
    /// grain. On the glass and the paint, which hold real highlights and
    /// edges, the bar is the specks, counted only where a pixel stands out
    /// from all eight of its neighbours too.
    static let flat: [SpeckMeasure.Region] = [
        .init(name: "floor left", x: 0.02, y: 0.80, w: 0.2, h: 0.18),
        .init(name: "floor right", x: 0.78, y: 0.80, w: 0.2, h: 0.18),
        .init(name: "wall", x: 0.05, y: 0.05, w: 0.9, h: 0.15),
    ]
    static let shaped: [SpeckMeasure.Region] = [
        .init(name: "glass", x: 0.42, y: 0.30, w: 0.16, h: 0.15),
        .init(name: "paint", x: 0.3, y: 0.56, w: 0.4, h: 0.12),
    ]

    /// Measured on the bar's terms: the share of pixels brighter than their
    /// 9 by 9 neighbourhood's median by more than 0.1 (linear) under 0.05
    /// per cent, and in flat places each pixel within 1.5 levels of 255 of
    /// that median on average. Before the light kept sharp was smoothed
    /// (2026-12-17), a draft's floor had 1.0 to 1.4 per cent and 14 to 18
    /// levels, a finished frame's floor 1.6 to 2.0 levels.
    @Test(arguments: [false, true])
    func theCarsSetIsNotSpeckled(finished: Bool) throws {
        let store = ImageStore()
        let image = try Self.render(try Self.set(store: store), store: store, finished: finished)
        let tag = finished ? "export" : "draft"
        Self.dump(image, "smooth-car-set-\(tag)")
        let shot = SpeckMeasure(image)
        for region in Self.flat + Self.shaped {
            let isFlat = Self.flat.contains { $0.name == region.name }
            let m = shot.measure(region, isolated: !isFlat)
            print("[smooth] \(tag) \(region.name): specks \(String(format: "%.3f", m.specks * 100))% grain \(String(format: "%.2f", m.grain))")
            #expect(m.specks < 0.0005, "\(tag) \(region.name) is speckled: \(m.specks * 100)% of its pixels")
            if isFlat {
                #expect(m.grain < 1.5, "\(tag) \(region.name) is grainy: \(m.grain) levels")
            }
        }
    }

    // MARK: A draft has the finished frame's light

    /// Where the dark floor mirrors the dark wall, which mirrors the
    /// studio's boxes, and the wall itself, which always matched.
    static let mirrored: [SpeckMeasure.Region] = [
        .init(name: "floor left", x: 0.02, y: 0.80, w: 0.2, h: 0.18),
        .init(name: "floor right", x: 0.78, y: 0.80, w: 0.2, h: 0.18),
        .init(name: "floor middle", x: 0.25, y: 0.86, w: 0.5, h: 0.12),
        .init(name: "floor far left", x: 0.02, y: 0.55, w: 0.18, h: 0.15),
        .init(name: "floor far right", x: 0.80, y: 0.55, w: 0.18, h: 0.15),
        .init(name: "wall", x: 0.05, y: 0.05, w: 0.9, h: 0.15),
    ]

    @Test func aDraftsFloorIsAsBrightAsTheFinishedFrames() throws {
        let store = ImageStore()
        let document = try Self.set(store: store)
        let draft = SpeckMeasure(try Self.render(document, store: store, finished: false))
        let finished = SpeckMeasure(try Self.render(document, store: store, finished: true))
        for region in Self.mirrored {
            let d = draft.mean(region), f = finished.mean(region)
            print("[smooth] \(region.name): draft \(String(format: "%.1f", d)) finished \(String(format: "%.1f", f)), \(String(format: "%+.1f", (d / f - 1) * 100))%")
            #expect(abs(d - f) <= f * 0.1, "\(region.name) is \(d) in a draft and \(f) finished")
        }
    }

    // MARK: What is not noise keeps its edge

    nonisolated(unsafe) static let tracer = LightTransport()

    /// A scene traced at `quality` with the light kept sharp smoothed, and
    /// the same scene unsmoothed at 256 samples a pixel: the detail that is
    /// really there, with next to no noise to pass for detail.
    static func pair(_ scene: LitScene, quality: LightTransport.Quality,
                     name: String) throws -> (on: SpeckMeasure, truth: SpeckMeasure) {
        let lt = try #require(Self.tracer)
        defer { lt.smoothsSharpLight = true }
        lt.smoothsSharpLight = false
        var deep = quality
        deep.samples = 256
        let truth = try #require(lt.render(scene, size: canvas, quality: deep)).image
        lt.smoothsSharpLight = true
        let on = try #require(lt.render(scene, size: canvas, quality: quality)).image
        dump(truth, "detail-\(name)-truth")
        dump(on, "detail-\(name)-smoothed")
        return (SpeckMeasure(on), SpeckMeasure(truth))
    }

    /// A rough concrete floor: grit a few millimetres across, under a soft box.
    static func concreteScene() -> LitScene {
        var concrete = NaturalMaterial.softTouchPlastic.material(tintHex: "#8C877F")
        concrete.roughness = 0.95
        concrete.surface?.pattern = MaterialPattern(kind: .noise, size: 0.003, colorHex: "#3B3833", contrast: 0.75,
                                                    sharpness: 0.9, roughness: 0.95)
        var scene = LitStudio.materialBalls(NaturalMaterial.glossyPlastic.material(tintHex: "#1E4A66"))
        scene.solids[0].material = concrete
        return scene
    }

    @Test(arguments: [false, true])
    func wordsAndAGrittyFloorKeepTheirDetail(finished: Bool) throws {
        let quality: LightTransport.Quality = finished ? .export : .canvas
        let tag = finished ? "export" : "draft"
        let words = try Self.pair(LitStudio.wordScene(bulbX: -1.2), quality: quality, name: "words-\(tag)")
        let wordsBox = SpeckMeasure.Region(name: "words", x: 0.2, y: 0.38, w: 0.6, h: 0.3)
        let w = (on: words.on.edgeEnergy(wordsBox), off: words.truth.edgeEnergy(wordsBox))
        let floor = try Self.pair(Self.concreteScene(), quality: quality, name: "concrete-\(tag)")
        let floorBox = SpeckMeasure.Region(name: "concrete", x: 0.05, y: 0.78, w: 0.9, h: 0.2)
        let f = (on: floor.on.edgeEnergy(floorBox), off: floor.truth.edgeEnergy(floorBox))
        print("[smooth] \(tag) edge energy: words \(String(format: "%.2f", w.on)) against \(String(format: "%.2f", w.off)) at 256 samples, concrete \(String(format: "%.2f", f.on)) against \(String(format: "%.2f", f.off))")
        #expect(w.on > w.off * 0.95, "the words lost their edge: \(w.on) against \(w.off)")
        #expect(f.on > f.off * 0.95, "the concrete lost its grit: \(f.on) against \(f.off)")
    }
}
