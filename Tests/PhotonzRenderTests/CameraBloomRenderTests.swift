import CoreGraphics
import CoreImage
import ImageIO
import Foundation
import Testing
import PhotonzCore
@testable import PhotonzRender

/// Bloom and halation from the camera (`light-shafts-and-lens-effects-drawn-
/// per-pixel-go`): a glow round the brightest parts of the frame.
///
/// The bar comes from the study of 41 launch films
/// (`queue/audits/2026-12-06-light-shafts-study.md`,
/// `Scripts/lens-effects-study.py`): round each blown highlight on a darker
/// surround, how much brighter the ring 2 to 4 px out is than the ring 10 to
/// 14 px out, as a share of the highlight's lift, read on the frame at 480 x
/// 270. Half the films glow past 0.15 (their p75 is 0.17). A white card on a
/// dark set must reach that at the camera's first step of bloom; with no
/// bloom Photonz draws a sharp edge, about nought.
@Suite("Camera bloom rendering")
struct CameraBloomRenderTests {

    typealias Pixels = SceneLightRenderTests.Pixels

    static let size = CGSize(width: 1920, height: 1080)
    static let setHex = "#11131A"
    static let card = CGRect(x: 780, y: 480, width: 360, height: 120)

    /// A dark set filling the frame and a white card in the middle, seen
    /// through `camera`.
    static func scene(_ camera: SceneCamera?, cardHex: String = "#FFFFFF", cardAt: CGRect = card) -> PhotonzDocument {
        let set = Layer(name: "Set", content: .annotation(AnnotationContent(
            shape: .rectangle, strokeWidth: 0, colorHex: setHex, start: .zero,
            end: CGPoint(x: size.width, y: size.height), fillColorHex: setHex)),
            frame: CGRect(origin: .zero, size: size))
        let piece = Layer(name: "Card", content: .annotation(AnnotationContent(
            shape: .rectangle, strokeWidth: 0, colorHex: cardHex, start: .zero,
            end: CGPoint(x: cardAt.width, y: cardAt.height), fillColorHex: cardHex)),
            frame: cardAt)
        var doc = PhotonzDocument(canvasSize: size, layers: [set, piece])
        doc.camera = camera
        return doc
    }

    static func render(_ doc: PhotonzDocument) throws -> Pixels {
        Pixels(try #require(DocumentRenderer().render(doc, store: ImageStore())))
    }

    /// The frame boxed down by `step` to the study's working size, each
    /// point its sRGB (red, green, blue) from 0 to 1.
    struct Small {
        var width: Int
        var height: Int
        var rgb: [(Double, Double, Double)]
        init(_ p: Pixels, step: Int = 4) {
            width = p.width / step
            height = p.height / step
            rgb = []
            rgb.reserveCapacity(width * height)
            for y in 0..<height {
                for x in 0..<width {
                    var r = 0.0, g = 0.0, b = 0.0
                    for dy in 0..<step {
                        for dx in 0..<step {
                            let i = ((y * step + dy) * p.width + (x * step + dx)) * 4
                            r += Double(p.data[i]); g += Double(p.data[i + 1]); b += Double(p.data[i + 2])
                        }
                    }
                    let n = Double(step * step) * 255
                    rgb.append((r / n, g / n, b / n))
                }
            }
        }
        func luma(_ i: Int) -> Double { 0.2126 * rgb[i].0 + 0.7152 * rgb[i].1 + 0.0722 * rgb[i].2 }
    }

    /// The rings round the highlights, as the study draws them: points 1 to
    /// 4 px from a highlight (luma over 0.9) and points 10 to 14 px from one.
    static func rings(_ s: Small) -> (near: [Int], far: [Int]) {
        var hi = [Bool](repeating: false, count: s.rgb.count)
        for i in hi.indices { hi[i] = s.luma(i) > 0.9 }
        // The highlights' outline, which is all a distance needs.
        var edge: [(Int, Int)] = []
        var lo = (x: s.width, y: s.height), up = (x: 0, y: 0)
        for y in 0..<s.height {
            for x in 0..<s.width where hi[y * s.width + x] {
                lo = (min(lo.x, x), min(lo.y, y)); up = (max(up.x, x), max(up.y, y))
                func open(_ nx: Int, _ ny: Int) -> Bool {
                    if nx < 0 || ny < 0 || nx >= s.width || ny >= s.height { return true }
                    return !hi[ny * s.width + nx]
                }
                if open(x - 1, y) || open(x + 1, y) || open(x, y - 1) || open(x, y + 1) { edge.append((x, y)) }
            }
        }
        var near: [Int] = [], far: [Int] = []
        guard !edge.isEmpty else { return ([], []) }
        for y in max(0, lo.y - 15)...min(s.height - 1, up.y + 15) {
            for x in max(0, lo.x - 15)...min(s.width - 1, up.x + 15) where !hi[y * s.width + x] {
                var best = Int.max
                for (ex, ey) in edge { best = min(best, (ex - x) * (ex - x) + (ey - y) * (ey - y)) }
                if best > 1, best <= 16 { near.append(y * s.width + x) }
                if best > 100, best <= 196 { far.append(y * s.width + x) }
            }
        }
        return (near, far)
    }

    /// The study's glow: how much brighter the near ring is than the far
    /// one, as a share of the highlight's lift over the far ring.
    static func glow(_ p: Pixels) -> Double {
        let s = Small(p)
        let (near, far) = rings(s)
        guard !near.isEmpty, !far.isEmpty else { return 0 }
        let nearL = near.map(s.luma).reduce(0, +) / Double(near.count)
        let farL = far.map(s.luma).reduce(0, +) / Double(far.count)
        return max(0, (nearL - farL) / max(0.95 - farL, 1e-3))
    }

    /// The study's halation: how much redder (red less blue) the near ring
    /// is than the far one.
    static func fringe(_ p: Pixels) -> Double {
        let s = Small(p)
        let (near, far) = rings(s)
        guard !near.isEmpty, !far.isEmpty else { return 0 }
        func red(_ ring: [Int]) -> Double { ring.map { s.rgb[$0].0 - s.rgb[$0].2 }.reduce(0, +) / Double(ring.count) }
        return red(near) - red(far)
    }

    /// The study's p75 across 41 launch films.
    static let glowBar = 0.15
    /// Halation is rare in the films and faint (median 0.004, p90 0.03,
    /// the strongest 0.10 on the study's reading,
    /// `2026-12-06-lens-glow-study-numbers.json`): at 40 it must read past
    /// the films' p90 and stay inside their strongest, so it reads as film
    /// and never as an orange outline.
    static let fringeBar = 0.03
    static let fringeCeiling = 0.10

    @Test("The glow programs compile on this Mac")
    func compiles() throws {
        do {
            _ = try CIKernel.kernels(withMetalString: LensGlow.source)
        } catch {
            Issue.record("\(error)")
        }
        #expect(LensGlow.kernels != nil)
    }

    @Test("A white card on a dark set glows like a launch film's at the camera's first step of bloom; with none it is sharp")
    func bloomBar() throws {
        let before = Self.glow(try Self.render(Self.scene(nil)))
        let after = Self.glow(try Self.render(Self.scene(SceneCamera(bloom: 40))))
        let full = Self.glow(try Self.render(Self.scene(SceneCamera(bloom: 100))))
        print(String(format: "[bloom] the study's glow: none %.3f, bloom 40 %.3f, bloom 100 %.3f (bar %.2f)",
                     before, after, full, Self.glowBar))
        #expect(before < 0.03)
        #expect(after >= Self.glowBar)
        #expect(full > after)
        // Still a card: the glow never washes the set out round it.
        #expect(full < 0.6)
    }

    @Test("Halation fringes a bright edge with film red; bloom alone stays the light's own colour")
    func halationBar() throws {
        let plain = Self.fringe(try Self.render(Self.scene(nil)))
        let bloomOnly = Self.fringe(try Self.render(Self.scene(SceneCamera(bloom: 40))))
        let halation = Self.fringe(try Self.render(Self.scene(SceneCamera(halation: 40))))
        print(String(format: "[halation] red less blue in the ring round the card: none %.3f, bloom %.3f, halation 40 %.3f (bar %.2f)",
                     plain, bloomOnly, halation, Self.fringeBar))
        #expect(halation >= Self.fringeBar)
        #expect(halation <= Self.fringeCeiling)
        #expect(abs(plain) < 0.01)
        #expect(abs(bloomOnly) < 0.01)
    }

    @Test("Nothing bright, nothing glows: a frame of mid tones is drawn as it was")
    func midTonesUntouched() throws {
        let plain = try Self.render(Self.scene(nil, cardHex: "#6A6E78"))
        let glowing = try Self.render(Self.scene(SceneCamera(bloom: 100, halation: 100), cardHex: "#6A6E78"))
        var worst = 0
        for i in plain.data.indices { worst = max(worst, abs(Int(plain.data[i]) - Int(glowing.data[i]))) }
        print("[bloom] mid tones under full bloom and halation: worst change \(worst) levels")
        #expect(worst <= 2)
    }

    @Test("Bloom is the same at every size the frame is drawn: a half-size render glows as much")
    func sizeIndependent() throws {
        let full = try Self.render(Self.scene(SceneCamera(bloom: 40)))
        let half = Pixels(try #require(DocumentRenderer().render(Self.scene(SceneCamera(bloom: 40)),
                                                                  store: ImageStore(), scale: 0.5)))
        let a = Self.glow(full)
        // The half-size frame read at half the box step lands on the same
        // 480 x 270 grid.
        let s = Small(half, step: 2)
        let (near, far) = Self.rings(s)
        let nearL = near.map(s.luma).reduce(0, +) / Double(max(near.count, 1))
        let farL = far.map(s.luma).reduce(0, +) / Double(max(far.count, 1))
        let b = max(0, (nearL - farL) / max(0.95 - farL, 1e-3))
        print(String(format: "[bloom] glow at full size %.3f, at half size %.3f", a, b))
        #expect(abs(a - b) < 0.03)
    }

    /// Not a check: with PHOTONZ_BLOOM_DUMP set to a folder, writes frames
    /// to look at.
    @Test("Frames of the glow, for a person to look at",
          .enabled(if: ProcessInfo.processInfo.environment["PHOTONZ_BLOOM_DUMP"] != nil))
    func dump() throws {
        let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["PHOTONZ_BLOOM_DUMP"] ?? "/tmp")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let looks: [(String, SceneCamera?)] = [
            ("none", nil), ("bloom-40", SceneCamera(bloom: 40)), ("bloom-100", SceneCamera(bloom: 100)),
            ("halation-40", SceneCamera(halation: 40)), ("both-40", SceneCamera(bloom: 40, halation: 40)),
        ]
        for (name, camera) in looks {
            var doc = Self.scene(camera)
            doc.layers.append(Layer(name: "Words", content: .text(TextContent(string: "Ship it", fontSize: 96,
                                                                                colorHex: "#FFFFFF")),
                                    frame: CGRect(x: 760, y: 700, width: 420, height: 130)))
            doc.layers.append(Layer(name: "Accent", content: .annotation(AnnotationContent(
                shape: .ellipse, strokeWidth: 0, colorHex: "#0A84FF", start: .zero,
                end: CGPoint(x: 160, y: 160), fillColorHex: "#0A84FF")),
                frame: CGRect(x: 300, y: 200, width: 160, height: 160)))
            let image = try #require(DocumentRenderer().render(doc, store: ImageStore()))
            let url = folder.appendingPathComponent("\(name).png") as CFURL
            let dest = try #require(CGImageDestinationCreateWithURL(url, "public.png" as CFString, 1, nil))
            CGImageDestinationAddImage(dest, image, nil)
            #expect(CGImageDestinationFinalize(dest))
        }
    }
}
