import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
import PhotonzCore
@testable import PhotonzRender

/// Measures how speckled a saved document's real light renders, the way the
/// speckle task measured the sports car reel (rendered-light-is-smooth-no-
/// static-or-speckle-on, audit 2026-12-18-rendered-light-is-smooth.json).
/// Off unless PHOTONZ_SPECK_DOC names a .photonz package.
///
///   PHOTONZ_SPECK_DOC=<doc> [PHOTONZ_SPECK_MS=44000] [PHOTONZ_SPECK_MODES=draft,export]
///     Scripts/test.sh --filter SpeckProbeTests/probe     the frame, measured by region
///   PHOTONZ_SPECK_FILES=a.png,b.png ... --filter SpeckProbeTests/measureFiles
///   PHOTONZ_SPECK_REPEAT=7 [PHOTONZ_SPECK_MODES=draft] ... --filter SpeckProbeTests/timing
///   PHOTONZ_SPECK_SPAN=34000-43966 PHOTONZ_SPECK_OUT=<dir> ... --filter SpeckProbeTests/frames
///
/// Modes: draft (the canvas's look, 852 wide), export (finished, 1920 wide),
/// or either with a width on the end (export852, draft1920). The regions are
/// the sports car frame's at 44 s.
@Suite("Speck probe", .serialized,
       .enabled(if: ProcessInfo.processInfo.environment["PHOTONZ_SPECK_DOC"] != nil))
struct SpeckProbeTests {
    static let env = ProcessInfo.processInfo.environment

    static func write(_ image: CGImage, _ path: String) {
        let url = URL(fileURLWithPath: path)
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { return }
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationFinalize(dest)
    }

    static let regions: [SpeckMeasure.Region] = [
        .init(name: "wall", x: 0.34, y: 0.0, w: 0.18, h: 0.22),
        .init(name: "floorL", x: 0.0, y: 0.62, w: 0.17, h: 0.37),
        .init(name: "floorR", x: 0.78, y: 0.64, w: 0.22, h: 0.35),
        .init(name: "floorMid", x: 0.55, y: 0.66, w: 0.2, h: 0.1),
        .init(name: "glass", x: 0.36, y: 0.31, w: 0.15, h: 0.06),
        .init(name: "paint", x: 0.56, y: 0.35, w: 0.18, h: 0.12),
    ]

    /// Flat patches inside the windscreen and on the bonnet, per framing
    /// (a finished 1080p frame is framed tighter than one 852 wide).
    static let wideFlat: [SpeckMeasure.Region] = [
        .init(name: "glassFlat", x: 0.423, y: 0.317, w: 0.082, h: 0.033),
        .init(name: "paintFlat", x: 0.552, y: 0.365, w: 0.106, h: 0.052),
    ]
    static let tightFlat: [SpeckMeasure.Region] = [
        .init(name: "glassFlat", x: 0.427, y: 0.333, w: 0.073, h: 0.037),
        .init(name: "paintFlat", x: 0.5625, y: 0.407, w: 0.115, h: 0.056),
    ]

    /// Where a draft's floor was darker than the finished frame's
    /// (a-draft-of-a-lit-scene-shows-the-same-light-on-i), and the wall and
    /// paint that matched: read as mean brightness, 0 to 255.
    static let lit: [SpeckMeasure.Region] = [
        .init(name: "floor front right", x: 0.55, y: 0.68, w: 0.20, h: 0.08),
        .init(name: "floor right", x: 0.78, y: 0.68, w: 0.20, h: 0.10),
        .init(name: "floor left", x: 0.02, y: 0.55, w: 0.15, h: 0.10),
        .init(name: "wall", x: 0.34, y: 0.0, w: 0.18, h: 0.22),
        .init(name: "paint", x: 0.56, y: 0.35, w: 0.18, h: 0.12),
    ]

    static func report(_ tag: String, _ image: CGImage, secs: Double, tight: Bool = false) {
        let shot = SpeckMeasure(image)
        var line = "[speck] \(tag) \(image.width)x\(image.height) \(String(format: "%.2f", secs))s"
        for r in [nil] + (regions + (tight ? tightFlat : wideFlat)).map(Optional.some) {
            let m = shot.measure(r)
            line += " | \(r?.name ?? "all") \(String(format: "%.3f", m.specks * 100))% g\(String(format: "%.2f", m.grain))"
        }
        print(line)
        print("[speck] \(tag) brightness" + lit.map { " | \($0.name) \(String(format: "%.1f", shot.mean($0)))" }.joined())
    }

    @Test func measureFiles() throws {
        guard let files = Self.env["PHOTONZ_SPECK_FILES"] else { return }
        for f in files.split(separator: ",") {
            guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: String(f)) as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else { continue }
            Self.report(URL(fileURLWithPath: String(f)).lastPathComponent, image, secs: 0, tight: image.width == 1920)
        }
    }

    /// Finished 1080p frames of the document, one after another a frame
    /// apart: the median wall time of all but the first.
    @Test func timing() throws {
        guard let n = Int(Self.env["PHOTONZ_SPECK_REPEAT"] ?? ""), Self.env["PHOTONZ_SPECK_SPAN"] == nil else { return }
        let path = try #require(Self.env["PHOTONZ_SPECK_DOC"])
        let store = ImageStore()
        let doc = try PackageIO.read(from: URL(fileURLWithPath: path), into: store)
        let renderer = DocumentRenderer()
        // PHOTONZ_SPECK_MODES=draft times the canvas's look (traced no
        // bigger than 1280) instead of a finished frame.
        renderer.finishesRealLight = Self.env["PHOTONZ_SPECK_MODES"] != "draft"
        var times: [Double] = []
        for k in 0..<(n + 1) {
            let shown = doc.drawn(atTimeMS: 44000 - k * 33)
            let t0 = CFAbsoluteTimeGetCurrent()
            _ = try #require(renderer.render(shown, store: store, scale: 1920 / doc.canvasSize.width))
            if k > 0 { times.append(CFAbsoluteTimeGetCurrent() - t0) }
        }
        times.sort()
        print("[speck] timing \(Self.env["PHOTONZ_SPECK_TAG"] ?? "") median \(String(format: "%.3f", times[times.count / 2]))s of \(times.map { String(format: "%.2f", $0) })")
    }

    /// Frames from..to (ms) at 30 a second, finished at 1080p or as a draft
    /// 852 wide, written as numbered PNGs into PHOTONZ_SPECK_OUT.
    @Test func frames() throws {
        guard let span = Self.env["PHOTONZ_SPECK_SPAN"] else { return }
        let parts = span.split(separator: "-").compactMap { Int($0) }
        let path = try #require(Self.env["PHOTONZ_SPECK_DOC"])
        let out = try #require(Self.env["PHOTONZ_SPECK_OUT"])
        let draft = Self.env["PHOTONZ_SPECK_MODES"] == "draft"
        let store = ImageStore()
        let doc = try PackageIO.read(from: URL(fileURLWithPath: path), into: store)
        let renderer = DocumentRenderer()
        renderer.finishesRealLight = !draft
        let scale = (draft ? 852 : 1920) / doc.canvasSize.width
        var k = 0
        var ms = parts[0]
        while ms <= parts[1] {
            let image = try #require(renderer.render(doc.drawn(atTimeMS: ms), store: store, scale: scale))
            Self.write(image, String(format: "%@/f%04d.png", out, k))
            k += 1
            ms = parts[0] + Int((Double(k) * 1000 / 30).rounded())
        }
        print("[speck] frames \(k) written")
    }

    @Test func probe() throws {
        guard Self.env["PHOTONZ_SPECK_SPAN"] == nil else { return }
        guard Self.env["PHOTONZ_SPECK_REPEAT"] == nil else { return }
        guard Self.env["PHOTONZ_SPECK_FILES"] == nil else { return }
        let path = try #require(Self.env["PHOTONZ_SPECK_DOC"])
        let out = Self.env["PHOTONZ_SPECK_OUT"] ?? "/tmp/speck"
        let tag = Self.env["PHOTONZ_SPECK_TAG"] ?? "run"
        let ms = Int(Self.env["PHOTONZ_SPECK_MS"] ?? "44000") ?? 44000
        let modes = (Self.env["PHOTONZ_SPECK_MODES"] ?? "draft,export").split(separator: ",").map(String.init)
        let store = ImageStore()
        let doc = try PackageIO.read(from: URL(fileURLWithPath: path), into: store)
        let shown = doc.drawn(atTimeMS: ms)
        for mode in modes {
            let renderer = DocumentRenderer()
            renderer.finishesRealLight = !mode.hasPrefix("draft")
            let width: CGFloat = mode.hasSuffix("852") ? 852 : mode.hasSuffix("1920") ? 1920 : mode == "draft" ? 852 : 1920
            let scale = width / doc.canvasSize.width
            let t0 = CFAbsoluteTimeGetCurrent()
            let image = try #require(renderer.render(shown, store: store, scale: scale))
            let secs = CFAbsoluteTimeGetCurrent() - t0
            Self.write(image, "\(out)/\(tag)-\(mode).png")
            Self.report("\(tag)-\(mode)", image, secs: secs, tight: mode == "export")
        }
    }
}
