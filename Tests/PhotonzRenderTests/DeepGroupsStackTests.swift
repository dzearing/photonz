import CoreGraphics
import Darwin
import Foundation
import PhotonzCore
import Testing
@testable import PhotonzRender

/// Groups inside groups, drawn and compared on a background thread's stack
/// (task `find-out-whether-exporting-a-picture-with-groups`).
///
/// A background thread has 512 KB of stack and every level of nesting takes
/// tens of kilobytes of it, so on 2026-12-25 a still picture quit the app as
/// its ninth group was made and a moving video at its sixth.
@Suite("Deep groups, on a background thread's stack")
struct DeepGroupsStackTests {

    static let depth = 40

    /// A box `depth` groups down, each group one point right of the last,
    /// sliding when `moving`.
    static func nested(_ depth: Int = depth, moving: Bool = false, x: CGFloat = 20)
        -> (document: PhotonzDocument, leaf: UUID, id: [UUID]) {
        nested(depth, moving: moving, x: x, ids: (0...depth).map { _ in UUID() })
    }

    static func nested(_ depth: Int, moving: Bool, x: CGFloat, ids: [UUID])
        -> (document: PhotonzDocument, leaf: UUID, id: [UUID]) {
        var node = Layer(id: ids[0], name: "Box", content: .annotation(AnnotationContent(
            shape: .rectangle, strokeWidth: 0, colorHex: "#FF0000",
            start: .zero, end: CGPoint(x: 30, y: 30), fillColorHex: "#FF0000")),
            frame: CGRect(x: x, y: 20, width: 30, height: 30))
        if moving {
            node.motions = [LayerMotion(property: .position, from: .point(CGPoint(x: x, y: 20)),
                                        to: .point(CGPoint(x: x + 60, y: 20)),
                                        timing: MotionTiming(startMS: 0, durationMS: 1_000),
                                        curve: .linear, repeats: .once)]
        }
        for level in 0..<depth {
            node = Layer(id: ids[level + 1], name: "Group \(level)",
                         content: .group(GroupContent(children: [node])),
                         frame: CGRect(x: 1, y: 0, width: 0, height: 0))
        }
        var document = PhotonzDocument(canvasSize: CGSize(width: 200, height: 80))
        if moving {
            node.time = LayerTime(inMS: 0, outMS: 2_000)
            document.durationMS = 2_000
        }
        document.layers = [node]
        return (document, ids[0], ids)
    }

    static func red(_ image: CGImage?, atX x: Int, y: Int) -> Bool {
        guard let image, let spot = image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)) else { return false }
        var pixel = [UInt8](repeating: 0, count: 4)
        pixel.withUnsafeMutableBytes { bytes in
            let context = CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                                    bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            context?.draw(spot, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        return pixel[0] > 180 && pixel[1] < 90 && pixel[2] < 90 && pixel[3] > 200
    }

    @Test("Comparing two versions 40 groups deep fits, and finds only what moved")
    func comparingFits() {
        let before = Self.nested()
        let after = Self.nested(Self.depth, moving: false, x: 90, ids: before.id)
        nonisolated(unsafe) var dirty = RenderDirty.full
        let used = BackgroundStack.bytes { dirty = RenderDiff.dirtyRegion(from: before.document, to: after.document) }
        #expect(used <= BackgroundStack.size, "\(used / 1024) KB of 512")
        guard case .rect(let region) = dirty else { Issue.record("\(dirty)"); return }
        #expect(region.contains(CGRect(x: 60, y: 20, width: 100, height: 30)), "\(region)")
        #expect(region.height < 60, "\(region)")
    }

    @Test("One moment of a video 40 groups deep fits, and the part has moved")
    func oneMomentFits() throws {
        let (document, leaf, _) = Self.nested(moving: true)
        nonisolated(unsafe) var shown: PhotonzDocument?
        let used = BackgroundStack.bytes { shown = document.drawn(atTimeMS: 500) }
        #expect(used <= BackgroundStack.size, "\(used / 1024) KB of 512")
        #expect(abs(try #require(shown?.layer(id: leaf)).frame.minX - 50) < 0.5)
    }

    @Test("Drawing a picture 40 groups deep fits, whole and for the window")
    func drawingFits() {
        let (document, _, _) = Self.nested()
        let store = ImageStore(), renderer = DocumentRenderer()
        nonisolated(unsafe) var whole: CGImage?, window: CGImage?
        let used = BackgroundStack.bytes { whole = renderer.render(document, store: store) }
        let usedByWindow = BackgroundStack.bytes {
            window = renderer.renderInteractive(document, store: store, contentScale: 1, colorSpace: nil)
        }
        #expect(used <= BackgroundStack.size, "\(used / 1024) KB of 512")
        #expect(usedByWindow <= BackgroundStack.size, "\(usedByWindow / 1024) KB of 512")
        // Forty groups, a point right each.
        #expect(Self.red(whole, atX: 75, y: 35))
        #expect(Self.red(window, atX: 75, y: 35))
    }

    @Test("The window's own redraw, one version after another, 40 groups deep")
    func windowRedraws() async throws {
        let before = Self.nested()
        let after = Self.nested(Self.depth, moving: false, x: 90, ids: before.id)
        let shown = Shown()
        let scheduler = RenderScheduler(store: ImageStore(), onDelivery: { await shown.take($0.image) })
        for document in [before.document, after.document] {
            scheduler.submit(document)
            await scheduler.waitUntilIdle()
        }
        let images = await shown.images
        try #require(images.count == 2)
        #expect(Self.red(images[0], atX: 75, y: 35) && !Self.red(images[0], atX: 150, y: 35))
        #expect(!Self.red(images[1], atX: 75, y: 35) && Self.red(images[1], atX: 150, y: 35))
    }

    private actor Shown {
        var images: [CGImage?] = []
        func take(_ image: CGImage?) { images.append(image) }
    }

    @Test("Exporting, saving and opening 40 groups deep, off the main thread")
    func filesFit() async throws {
        let (document, leaf, _) = Self.nested()
        let store = ImageStore(), renderer = DocumentRenderer()
        nonisolated(unsafe) var svg: Data?, tile: CGImage?, opened: PhotonzDocument?
        let url = FileManager.default.temporaryDirectory.appending(path: "deep-\(UUID().uuidString).photonz")
        defer { try? FileManager.default.removeItem(at: url) }
        let used = [
            BackgroundStack.bytes { svg = SVGExporter.data(document, store: store, renderer: renderer)?.data },
            BackgroundStack.bytes { tile = renderer.thumbnail(for: document.layers[0].id, in: document, store: store, maxDimension: 80) },
            BackgroundStack.bytes { try? PackageIO.write(document, store: store, to: url) },
            BackgroundStack.bytes { opened = try? PackageIO.read(from: url, into: store) },
        ]
        #expect(used.allSatisfy { $0 <= BackgroundStack.size }, "\(used.map { $0 / 1024 }) KB of 512")
        #expect(svg != nil && tile != nil)
        #expect(RoomyStack.run(for: document) { opened == document && opened?.layer(id: leaf) != nil })
        let png = await ExportSizer(renderer: renderer, store: store)
            .data(of: document, frameID: nil, scale: 2, format: .png, quality: 1)
        #expect(png != nil)
    }
}

/// Runs work on a thread that says it has a background thread's 512 KB of
/// stack and has 15.5 MB more below it, so work that would have run off the
/// end is measured instead of taking the tests down with it.
enum BackgroundStack {
    static let size = 512 << 10

    private final class Work {
        let body: () -> Void
        init(_ body: @escaping () -> Void) { self.body = body }
    }

    static func bytes(_ body: @escaping () -> Void) -> Int {
        let whole = 16 << 20
        var raw: UnsafeMutableRawPointer?
        guard posix_memalign(&raw, Int(getpagesize()), whole) == 0, let base = raw else { return Int.max }
        defer { free(base) }
        memset(base, 0xA5, whole)
        var attributes = pthread_attr_t()
        pthread_attr_init(&attributes)
        defer { pthread_attr_destroy(&attributes) }
        pthread_attr_setstack(&attributes, base + (whole - size), size)
        let context = Unmanaged.passRetained(Work(body)).toOpaque()
        var thread: pthread_t?
        guard pthread_create(&thread, &attributes, { context in
            Unmanaged<Work>.fromOpaque(context).takeRetainedValue().body()
            return nil
        }, context) == 0, let thread else { return Int.max }
        pthread_join(thread, nil)
        let bytes = base.assumingMemoryBound(to: UInt8.self)
        var untouched = 0
        while untouched < whole, bytes[untouched] == 0xA5 { untouched += 1 }
        return whole - untouched
    }
}
