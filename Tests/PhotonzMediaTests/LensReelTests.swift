import AVFoundation
import CoreGraphics
import Foundation
import PhotonzCore
@testable import PhotonzMedia
import PhotonzRender
import Testing

/// The real lens's two moves as films (a-real-camera-lens-focal-length-in-millimetres-a):
/// a five second focus pull from the far card to the near one, and a five
/// second dolly zoom that holds the middle card one size while the set looms.
/// Written only when `PHOTONZ_LENS_REEL` names a folder; checked always, on a
/// short low sample run.
@Suite("A real lens on film: a focus pull and a dolly zoom", .serialized)
struct LensReelTests {
    static let canvas = CGSize(width: 1920, height: 1080)
    static let depths: [Double] = [0, 180, 360, 540, 720]
    static let across: [Double] = [-600, -300, 0, 300, 600]

    static func rect(_ frame: CGRect, fill: String, name: String) -> Layer {
        Layer(name: name, content: .annotation(AnnotationContent(
            shape: .rectangle, strokeWidth: 0, colorHex: fill, start: .zero,
            end: CGPoint(x: frame.width, y: frame.height), fillColorHex: fill)), frame: frame)
    }

    /// The set: a dark wall with a grid of faint marks painted on it, so its
    /// own size reads. One picture, so the tracer packs one piece for it.
    static func setPicture() -> CGImage {
        let width = Int(canvas.width), height = Int(canvas.height)
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let mark = (x - 100) % 216 < 12 && (y - 100) % 216 < 12 && x >= 100 && y >= 100
                let i = (y * width + x) * 4
                bytes[i] = mark ? 0x4A : 0x2A; bytes[i + 1] = mark ? 0x43 : 0x26; bytes[i + 2] = mark ? 0x3B : 0x22
            }
        }
        let context = CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8,
                                bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        return context.makeImage()!
    }

    /// Five pale cards half a metre apart in depth on a dark set under a real
    /// spot, seen through a `mm` lens `metres` from the wall, on a five second
    /// clock.
    static func document(mm: Double, metres: Double, depths: [Double] = depths, across: [Double] = across,
                         store: ImageStore = ImageStore()) -> PhotonzDocument {
        var doc = PhotonzDocument(canvasSize: canvas)
        var camera = SceneCamera.default.applying(.number(mm), for: .cameraFocalLength)
        let unit = LitStage.metresPerPoint(canvas)
        let eye = camera.canvasDistance(canvas: canvas) / unit
        camera.depth = eye - metres / unit
        doc.camera = camera
        doc.layers = [Layer(name: "Set", content: .image(store.register(setPicture())),
                            frame: CGRect(origin: .zero, size: canvas))]
        for (i, z) in depths.enumerated() {
            let k = eye / (eye - camera.depth - z)
            let side = 36.0
            var card = rect(CGRect(x: 960 + across[i] / k - side / 2, y: 540 - side / 2, width: side, height: side),
                            fill: ["#E8E2D8", "#E9C46A", "#F4A261", "#2A9D8F", "#E76F51"][i], name: "Card \(i)")
            card.turn3D = LayerTurn3D(depth: z)
            doc.layers.append(card)
        }
        doc.durationMS = 5000
        doc.turnLight(on: true)
        doc.setLightKind(.spot)
        doc.light?.angle = 150
        doc.light?.altitude = 40
        return doc
    }

    static func cardIDs(_ doc: PhotonzDocument) -> [UUID] {
        doc.layers.filter { $0.name.hasPrefix("Card") }.map(\.id)
    }

    static func focusPull(store: ImageStore = ImageStore()) -> PhotonzDocument {
        var doc = document(mm: 135, metres: 4, store: store)
        let ids = cardIDs(doc)
        doc.pullFocus(from: ids[0], to: ids[4], atMS: 500, durationMS: 4000)
        return doc
    }

    static let dollyDepths: [Double] = [0, 0, 180, 180, 360]
    static let dollyAcross: [Double] = [-600, 600, -300, 300, 0]
    static let dollySubject = 4

    static func dollyZoom(store: ImageStore = ImageStore()) -> PhotonzDocument {
        // Two metres from the wall, so the subject is close and the wall a
        // metre behind it looms half again as large as the lens lengthens.
        // The subject is the nearest card, in the middle, with the rest
        // behind it, so nothing crosses in front of it as the lens backs out.
        var doc = document(mm: 40, metres: 2, depths: dollyDepths, across: dollyAcross, store: store)
        let ids = cardIDs(doc)
        doc.focusLens(on: ids[dollySubject], atMS: 0)
        doc.addCameraMove(.dollyZoom, atMS: 500, durationMS: 4000)
        return doc
    }

    /// How wide a card is drawn at `ms`, in canvas points (the projection
    /// the canvas and the lit room share on the set's plane).
    static func drawnWidth(_ doc: PhotonzDocument, card: Int, atMS ms: Int) -> Double {
        let posed = doc.drawn(atTimeMS: ms)
        let projection = Projection3D(camera: posed.camera, canvas: canvas)
        let layer = posed.layers.filter { $0.name.hasPrefix("Card") }[card]
        let z = layer.turn3D?.depth ?? 0
        let f = layer.frame
        guard let a = projection.project(Point3D(x: Double(f.minX), y: Double(f.midY), z: z)),
              let b = projection.project(Point3D(x: Double(f.maxX), y: Double(f.midY), z: z)) else { return 0 }
        return Double(b.x - a.x)
    }

    @Test("The dolly zoom holds the middle card's size while the far set grows")
    func dollyZoomHoldsTheSubject() {
        let doc = Self.dollyZoom()
        let start = Self.drawnWidth(doc, card: Self.dollySubject, atMS: 500)
        let end = Self.drawnWidth(doc, card: Self.dollySubject, atMS: 4500)
        let farStart = Self.drawnWidth(doc, card: 0, atMS: 500), farEnd = Self.drawnWidth(doc, card: 0, atMS: 4500)
        print("[lens] dolly zoom: middle card \(start) -> \(end) points, far card \(farStart) -> \(farEnd)")
        #expect(abs(end - start) / start < 0.01)
        #expect(farEnd > farStart * 1.4, "what is behind the subject looms")
    }

    @Test("Write the focus pull and the dolly zoom as 5 s films")
    func writeReels() async throws {
        guard let folder = ProcessInfo.processInfo.environment["PHOTONZ_LENS_REEL"] else { return }
        let store = ImageStore()
        let only = ProcessInfo.processInfo.environment["PHOTONZ_LENS_REEL_ONLY"]
        for (name, doc) in [("focus-pull", Self.focusPull(store: store)), ("dolly-zoom", Self.dollyZoom(store: store))]
        where only == nil || only == name {
            let plan = DocumentVideoExport.plan(durationMS: doc.documentDurationMS, canvasSize: doc.canvasSize,
                                                format: .mp4, quality: .high)
            let out = URL(fileURLWithPath: folder).appendingPathComponent("lens-\(name).mp4")
            try? FileManager.default.removeItem(at: out)
            let began = Date()
            // As Export does: one renderer for the film, drawing into the
            // writer's own buffers.
            let renderer = DocumentRenderer()
            renderer.finishesRealLight = true
            try await DocumentMovieWriter.write(plan: plan, mix: [], soundURLs: [:], to: out,
                                                pictures: .drawnInto { ms, buffer in
                let drawn = autoreleasepool {
                    renderer.render(doc.drawn(atTimeMS: ms), store: store, scale: 1, into: buffer)
                }
                if ms % 1000 == 0 {
                    FileHandle.standardError.write(Data("[lens] \(name) \(ms) ms after \(Int(Date().timeIntervalSince(began))) s\n".utf8))
                }
                return drawn
            })
            print("[lens] wrote \(out.path)")
        }
    }
}

