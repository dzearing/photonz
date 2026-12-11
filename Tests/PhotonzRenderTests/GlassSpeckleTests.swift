import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
import PhotonzCore
@testable import PhotonzRender

/// Clear glass under a real light came out covered in grainy white speckle,
/// on the glass and on the glossy floor seen through it, even in a finished
/// export (the Lamplighter reel, 2026-12-10: its panes at 11 s, a speckled
/// disc on the floor under a pane at 6 s and 17 s).
@Suite("Real light, clear glass without speckle", .serialized)
struct GlassSpeckleTests {

    /// A picture's brightness as it is SEEN, 0 to 1 (sRGB luma): grain on a
    /// dark pane is plain to the eye long before it is much light.
    struct Seen {
        let width: Int, height: Int
        let luma: [Float]

        init(_ image: CGImage) {
            width = image.width
            height = image.height
            var bytes = [UInt8](repeating: 0, count: width * height * 4)
            bytes.withUnsafeMutableBytes { raw in
                CGContext(data: raw.baseAddress, width: image.width, height: image.height,
                          bitsPerComponent: 8, bytesPerRow: image.width * 4,
                          space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?
                    .draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            }
            var out = [Float](repeating: 0, count: width * height)
            for i in 0..<(width * height) {
                out[i] = (0.2126 * Float(bytes[i * 4]) + 0.7152 * Float(bytes[i * 4 + 1])
                          + 0.0722 * Float(bytes[i * 4 + 2])) / 255
            }
            luma = out
        }

        /// Pixels brighter than the middle of their 5 by 5 neighbourhood by
        /// more than `by` (as seen), per thousand pixels of `box` (a share
        /// of the picture, 0 to 1 each way).
        func specks(in box: CGRect, by: Float = 0.08) -> Double {
            let x0 = max(2, Int(box.minX * CGFloat(width))), x1 = min(width - 2, Int(box.maxX * CGFloat(width)))
            let y0 = max(2, Int(box.minY * CGFloat(height))), y1 = min(height - 2, Int(box.maxY * CGFloat(height)))
            guard x0 < x1, y0 < y1 else { return 0 }
            var count = 0, seen = 0
            var window = [Float](repeating: 0, count: 25)
            for y in y0..<y1 {
                for x in x0..<x1 {
                    var k = 0
                    for dy in -2...2 { for dx in -2...2 { window[k] = luma[(y + dy) * width + x + dx]; k += 1 } }
                    window.sort()
                    if luma[y * width + x] - window[12] > by { count += 1 }
                    seen += 1
                }
            }
            return Double(count) * 1000 / Double(max(seen, 1))
        }

        func mean(in box: CGRect) -> Double {
            let x0 = Int(box.minX * CGFloat(width)), x1 = Int(box.maxX * CGFloat(width))
            let y0 = Int(box.minY * CGFloat(height)), y1 = Int(box.maxY * CGFloat(height))
            var total = 0.0, n = 0
            for y in y0..<y1 { for x in x0..<x1 { total += Double(luma[y * width + x]); n += 1 } }
            return total / Double(max(n, 1))
        }
    }

    static func write(_ image: CGImage, to url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { return }
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationFinalize(dest)
    }

    /// The Lamplighter set as the reel script built it on 2026-12-10
    /// (`Fixtures/lamplighter-glass.photonz`): six clear glass panes over a
    /// glossy near-black floor, a bulb and a big rim spot in front of them.
    static func lamplighter() throws -> (PhotonzDocument, ImageStore) {
        let url = try #require(Bundle.module.url(forResource: "Fixtures/lamplighter-glass", withExtension: "photonz"))
        let store = ImageStore()
        return (try PackageIO.read(from: url, into: store), store)
    }

    /// A frame of `document` at `seconds`, drawn as a video export draws
    /// it (finished real light), `width` pixels wide.
    static func frame(_ document: PhotonzDocument, _ store: ImageStore, at seconds: Double,
                      width: CGFloat = 640) throws -> Seen {
        let renderer = DocumentRenderer(forStills: false)
        renderer.finishesRealLight = true
        let image = try #require(renderer.render(document.drawn(atTimeMS: Int(seconds * 1000)), store: store,
                                                 scale: width / document.canvasSize.width))
        if let out = ProcessInfo.processInfo.environment["PHOTONZ_LAMP_OUT"] {
            Self.write(image, to: URL(fileURLWithPath: out).appendingPathComponent("suite-\(seconds).png"))
        }
        return Seen(image)
    }

    /// The panes seen straight on at 11 s: each face mirrors a few percent
    /// of the glossy floor's highlight of the rim light, and with the
    /// reflection taken by only the few samples whose pick fell under that
    /// share, every pixel's count of them differed: at this size 109 and
    /// 134 specks per thousand pixels on two panes before 2026-12-11, 13
    /// and 39 after (94 and 115, then 9 and 28, in a frame 1280 wide).
    @Test func panesAtElevenSecondsAreSmooth() throws {
        let (document, store) = try Self.lamplighter()
        let seen = try Self.frame(document, store, at: 11)
        let three = seen.specks(in: CGRect(x: 0.36, y: 0.58, width: 0.16, height: 0.13))
        let four = seen.specks(in: CGRect(x: 0.54, y: 0.56, width: 0.17, height: 0.17))
        print(String(format: "[glass] panes at 11 s: %.1f and %.1f specks per thousand", three, four))
        #expect(three <= 30 && four <= 55, "speckled glass: \(three), \(four)")
    }

    /// The floor under a pane at 17 s: a disc of white speckle where the
    /// floor's glossy lobe was picked for only half its samples on a floor
    /// nearly black, and the glass it mirrored took its reflection by a few.
    @Test func floorUnderAPaneIsSmooth() throws {
        let (document, store) = try Self.lamplighter()
        let seen = try Self.frame(document, store, at: 17)
        let disc = seen.specks(in: CGRect(x: 0.59, y: 0.72, width: 0.13, height: 0.22))
        print(String(format: "[glass] floor at 17 s: %.1f specks per thousand", disc))
        #expect(disc <= 2, "speckled floor: \(disc)")
    }

    /// Panes no longer throw black shadows: light that goes straight through
    /// a clear pane's parallel faces reaches the floor and the wall behind,
    /// less the few percent the faces mirror. At 23.5 s, looking along the
    /// row from low, the panes' region was 0.142 bright (as seen) and is
    /// about 0.33 with the light let through.
    @Test func panesLetLightThrough() throws {
        let (document, store) = try Self.lamplighter()
        let seen = try Self.frame(document, store, at: 23.5)
        let mean = seen.mean(in: CGRect(x: 0.08, y: 0.02, width: 0.82, height: 0.45))
        print(String(format: "[glass] panes region at 23.5 s: %.3f", mean))
        #expect(mean > 0.22, "the panes still shadow what is behind them: \(mean)")
    }

    /// The Lamplighter set (`Scripts/lamplighter-reel.mjs --save`), its
    /// frames drawn as an export draws them, and the speckle measured where
    /// the reel showed it. Opt in: `PHOTONZ_LAMP_DOC=<file.photonz>`, and
    /// `PHOTONZ_LAMP_OUT=<folder>` keeps the frames. For hunting a cause:
    /// `PHOTONZ_LAMP_AT=<seconds>` one frame only, `PHOTONZ_LAMP_HAZE`
    /// the air's haze, `PHOTONZ_LAMP_NO_PANES` hides the panes,
    /// `PHOTONZ_LAMP_STILL` draws at still quality, `PHOTONZ_LAMP_PINHOLE`
    /// with no depth of field.
    @Test func lamplighterFrames() throws {
        guard let path = ProcessInfo.processInfo.environment["PHOTONZ_LAMP_DOC"] else { return }
        let out = ProcessInfo.processInfo.environment["PHOTONZ_LAMP_OUT"].map { URL(fileURLWithPath: $0) }
        let store = ImageStore()
        var document = try PackageIO.read(from: URL(fileURLWithPath: path), into: store)
        if let haze = ProcessInfo.processInfo.environment["PHOTONZ_LAMP_HAZE"].flatMap(Double.init) {
            document.light?.haze = haze
        }
        if ProcessInfo.processInfo.environment["PHOTONZ_LAMP_NO_PANES"] != nil {
            for i in document.layers.indices where document.layers[i].name.hasPrefix("Pane") {
                document.layers[i].isVisible = false
            }
        }
        let renderer = DocumentRenderer(forStills: ProcessInfo.processInfo.environment["PHOTONZ_LAMP_STILL"] != nil)
        renderer.finishesRealLight = true
        let scale = 1280 / document.canvasSize.width
        // `PHOTONZ_LAMP_SEQ=3-9,17-24@12`: every frame of those spans at
        // that rate, 960 wide, numbered in order into `PHOTONZ_LAMP_OUT`
        // (a before and an after reel, encoded outside).
        if let seq = ProcessInfo.processInfo.environment["PHOTONZ_LAMP_SEQ"], let out {
            let parts = seq.split(separator: "@")
            let rate = parts.count > 1 ? Double(parts[1]) ?? 12 : 12
            var index = 0
            for span in parts[0].split(separator: ",") {
                let ends = span.split(separator: "-").compactMap { Double($0) }
                guard ends.count == 2 else { continue }
                var t = ends[0]
                while t < ends[1] {
                    let image = try #require(renderer.render(document.drawn(atTimeMS: Int((t * 1000).rounded())),
                                                             store: store, scale: 960 / document.canvasSize.width))
                    Self.write(image, to: out.appendingPathComponent(String(format: "seq-%04d.png", index)))
                    print(String(format: "[glass] seq %04d at %.3f s", index, t))
                    index += 1
                    t += 1 / rate
                }
            }
            return
        }
        let only = ProcessInfo.processInfo.environment["PHOTONZ_LAMP_AT"].flatMap(Double.init)
        for (seconds, boxes) in Self.lamplighterBoxes where only == nil || only == seconds {
            let started = Date()
            var posed = document.drawn(atTimeMS: Int(seconds * 1000))
            if ProcessInfo.processInfo.environment["PHOTONZ_LAMP_PINHOLE"] != nil { posed.camera?.lens?.aperture = nil }
            let image = try #require(renderer.render(posed, store: store, scale: scale))
            let took = Date().timeIntervalSince(started)
            if let out { Self.write(image, to: out.appendingPathComponent("f-\(seconds).png")) }
            let seen = Seen(image)
            let counts = boxes.map { name, box in
                String(format: "%@ %.1f (mean %.3f)", name, seen.specks(in: box), seen.mean(in: box))
            }
            print(String(format: "[glass] %.1f s in %.1f s: ", seconds, took) + counts.joined(separator: ", "))
        }
    }

    /// Where the Lamplighter's speckle was, as shares of the frame.
    static let lamplighterBoxes: [(Double, [(String, CGRect)])] = [
        (6, [("floor disc", CGRect(x: 0.34, y: 0.80, width: 0.13, height: 0.19))]),
        (7.5, [("floor", CGRect(x: 0.55, y: 0.75, width: 0.25, height: 0.24))]),
        (11, [("pane 3", CGRect(x: 0.36, y: 0.58, width: 0.16, height: 0.13)),
              ("pane 4", CGRect(x: 0.54, y: 0.56, width: 0.17, height: 0.17))]),
        (17, [("floor disc", CGRect(x: 0.59, y: 0.72, width: 0.13, height: 0.22))]),
        (18.5, [("pane", CGRect(x: 0.42, y: 0.62, width: 0.15, height: 0.16))]),
        (23.5, [("panes", CGRect(x: 0.08, y: 0.02, width: 0.82, height: 0.45))]),
    ]
}
