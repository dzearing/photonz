import AVFoundation
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import PhotonzCore
@testable import PhotonzMedia
@testable import PhotonzRender
import Testing
import UniformTypeIdentifiers

/// The reels for the user to judge (task
/// `a-finish-pass-for-the-whole-edit-one-look-with-g`): a short edit, a
/// Midnight title page then a real app screenshot, filmed plain and under a
/// look through the app's own export, a third reel walking through all six
/// looks on the screenshot, and a contact sheet of every look.
///
/// Not part of the suite: it writes files the audit carries. Run it with
///
///     PHOTONZ_REEL=1 PHOTONZ_REEL_DIR=queue/audits swift test --filter FinishLookReel
@Suite("A reel of the finish looks", .serialized,
       .enabled(if: ProcessInfo.processInfo.environment["PHOTONZ_REEL"] == "1"))
struct FinishLookReelTests {

    static let canvas = CGSize(width: 1920, height: 1080)
    static let lengthMS = 6000
    static let prefix = "2026-12-07-finish-looks"
    /// A real screenshot of the app, framed on a backdrop, from the sizzle
    /// benchmark.
    static let screenshot = "queue/audits/2026-11-28-sizzle-benchmark/photonz-framed-colour-panel-5s.png"

    static func edit(store: ImageStore) throws -> PhotonzDocument {
        var doc = PhotonzDocument(canvasSize: canvas)
        doc.durationMS = lengthMS
        let url = URL(fileURLWithPath: screenshot)
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let picture = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let ref = store.register(picture)
        var shot = Layer(name: "App", content: .image(ref), frame: CGRect(origin: .zero, size: canvas))
        shot.time = LayerTime(inMS: 3000, outMS: lengthMS)
        var floor = Layer(name: "Floor",
                          content: .annotation(AnnotationContent(shape: .rectangle, colorHex: "#0C0E14")),
                          frame: CGRect(origin: .zero, size: canvas))
        floor.time = LayerTime(inMS: 0, outMS: lengthMS)
        doc.layers = [floor, shot]
        let landed = doc.insertTitle(.midnight, atTimeMS: 0)
        _ = try #require(landed)
        return doc
    }

    static func looked(_ doc: PhotonzDocument, _ look: FinishLook?) -> PhotonzDocument {
        guard let look else { return doc }
        var doc = doc
        doc.addLook(look)
        return doc
    }

    static let sheetMoments = [900, 2200, 3600, 5200]

    @Test("Film plain, a look, and every look; write the contact sheet")
    func film() async throws {
        let environment = ProcessInfo.processInfo.environment
        let directory = URL(fileURLWithPath: environment["PHOTONZ_REEL_DIR"]
                            ?? FileManager.default.temporaryDirectory.path)
        let store = ImageStore()
        let plain = try Self.edit(store: store)
        let plan = DocumentVideoExport.plan(durationMS: Self.lengthMS, canvasSize: Self.canvas,
                                            format: .mp4, quality: .high, size: .p1080)
        for (slug, look) in [("before-plain", FinishLook?.none), ("after-cinematic-dark", .cinematicDark),
                             ("after-warm-film", .warmFilm)] {
            let doc = Self.looked(plain, look)
            let mp4 = directory.appendingPathComponent("\(Self.prefix)-\(slug).mp4")
            try await DocumentMovieWriter.write(plan: plan, mix: [], soundURLs: [:], to: mp4, frames: { ms in
                DocumentRenderer().render(doc.drawn(atTimeMS: ms), store: store)
            })
            print("[reel] \(mp4.path)")
        }
        // Every look in turn on the screenshot, a second and a half each,
        // with the plain picture first.
        let order: [FinishLook?] = [nil] + FinishLook.allCases.map(Optional.some)
        let docs = order.map { Self.looked(plain, $0) }
        let each = 1500
        let walkPlan = DocumentVideoExport.plan(durationMS: each * order.count, canvasSize: Self.canvas,
                                                format: .mp4, quality: .high, size: .p1080)
        let tour = directory.appendingPathComponent("\(Self.prefix)-every-look.mp4")
        try await DocumentMovieWriter.write(plan: walkPlan, mix: [], soundURLs: [:], to: tour, frames: { ms in
            let index = min(ms / each, docs.count - 1)
            return DocumentRenderer().render(docs[index].drawn(atTimeMS: 3600 + ms % each), store: store)
        })
        print("[reel] \(tour.path)")

        // What a look costs a frame: the 1080p frame at 3.6 s (the screenshot
        // under the title's last moment) drawn 20 times, plain and under each
        // look, the median of each.
        let renderer = DocumentRenderer()
        func median(_ doc: PhotonzDocument) -> Double {
            _ = renderer.render(doc.drawn(atTimeMS: 3600), store: store)
            var times: [Double] = []
            for step in 0..<20 {
                let start = DispatchTime.now().uptimeNanoseconds
                _ = renderer.render(doc.drawn(atTimeMS: 3600 + step), store: store)
                times.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
            }
            return times.sorted()[times.count / 2]
        }
        var costs = ["plain \(String(format: "%.1f", median(plain))) ms"]
        for look in FinishLook.allCases {
            costs.append("\(look.title) \(String(format: "%.1f", median(Self.looked(plain, look)))) ms")
        }
        print("[reel] 1080p frame, median of 20 draws: " + costs.joined(separator: ", "))

        var rows: [(String, [CGImage])] = []
        for (look, doc) in zip(order, docs) {
            rows.append((look?.title ?? "Plain", Self.sheetMoments.compactMap { ms in
                DocumentRenderer().render(doc.drawn(atTimeMS: ms), store: store)
            }))
        }
        let sheet = try #require(Self.contactSheet(rows))
        let sheetURL = directory.appendingPathComponent("\(Self.prefix)-contact.png")
        let destination = try #require(CGImageDestinationCreateWithURL(sheetURL as CFURL,
                                                                       UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, sheet, nil)
        #expect(CGImageDestinationFinalize(destination))
        print("[reel] contact sheet \(sheetURL.path)")
    }

    static func contactSheet(_ rows: [(String, [CGImage])],
                             thumb: CGSize = CGSize(width: 384, height: 216)) -> CGImage? {
        let label: CGFloat = 200, gap: CGFloat = 10, header: CGFloat = 40
        let columns = sheetMoments.count
        let width = Int(label + (thumb.width + gap) * CGFloat(columns) + gap)
        let height = Int(header + (thumb.height + gap) * CGFloat(rows.count) + gap)
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(CGColor(srgbRed: 0.09, green: 0.1, blue: 0.13, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let white = CGColor(gray: 1, alpha: 1), dim = CGColor(gray: 0.7, alpha: 1)
        for (column, ms) in sheetMoments.enumerated() {
            DepthReelStudyTests.draw(String(format: "%.1f s", Double(ms) / 1000),
                                     at: CGPoint(x: label + gap + CGFloat(column) * (thumb.width + gap),
                                                 y: CGFloat(height) - 28),
                                     size: 15, in: context, colour: dim)
        }
        for (row, entry) in rows.enumerated() {
            let y = CGFloat(height) - header - CGFloat(row + 1) * (thumb.height + gap)
            DepthReelStudyTests.draw(entry.0, at: CGPoint(x: 16, y: y + thumb.height / 2 - 6), size: 17,
                                     in: context, colour: white)
            for (column, image) in entry.1.enumerated() {
                context.interpolationQuality = .high
                context.draw(image, in: CGRect(x: label + gap + CGFloat(column) * (thumb.width + gap), y: y,
                                               width: thumb.width, height: thumb.height))
            }
        }
        return context.makeImage()
    }
}
