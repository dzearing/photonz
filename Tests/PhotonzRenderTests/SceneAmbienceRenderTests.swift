import CoreGraphics
import CoreImage
import ImageIO
import Foundation
import Testing
import PhotonzCore
@testable import PhotonzRender

/// The set dressed with light (`the-set-is-dressed-with-light-not-clip-art-
/// shape`): window light, shimmer, bounce and haze drawn by the scene light.
@Suite("Scene light ambience rendering")
struct SceneAmbienceRenderTests {

    typealias Pixels = SceneLightRenderTests.Pixels

    /// A lavender set filling 640 x 360, a grey card lifted off it, and dark
    /// words on the card.
    static func scene(_ light: SceneLight?, store: ImageStore, cardDepth: Double = 0,
                      setHex: String = "#E9E3FB", card showsCard: Bool = true,
                      cardHex: String = "#FFFFFF") -> PhotonzDocument {
        let size = CGSize(width: 640, height: 360)
        let set = Layer(name: "Set", content: .annotation(AnnotationContent(
            shape: .rectangle, strokeWidth: 0, colorHex: setHex, start: .zero,
            end: CGPoint(x: size.width, y: size.height), fillColorHex: setHex)),
            frame: CGRect(origin: .zero, size: size))
        var card = Layer(name: "Card", content: .annotation(AnnotationContent(
            shape: .rectangle, strokeWidth: 0, colorHex: cardHex, start: .zero,
            end: CGPoint(x: 360, y: 180), fillColorHex: cardHex)),
            frame: CGRect(x: 140, y: 90, width: 360, height: 180))
        if cardDepth > 0 { card.turn3D = LayerTurn3D(depth: cardDepth) }
        var words = Layer(name: "Words", content: .text(TextContent(string: "Ship it", fontSize: 64, colorHex: "#1A1033")),
                          frame: CGRect(x: 200, y: 140, width: 260, height: 80))
        if cardDepth > 0 { words.turn3D = LayerTurn3D(depth: cardDepth) }
        var doc = PhotonzDocument(canvasSize: size, layers: showsCard ? [set, card, words] : [set])
        doc.durationMS = 4000
        doc.light = light
        return doc
    }

    static func render(_ doc: PhotonzDocument, atMS ms: Int = 0, store: ImageStore) throws -> Pixels {
        var shown = doc
        shown.light = doc.light?.shown(atMS: ms, cycleMS: max(1, doc.documentDurationMS))
        return Pixels(try #require(DocumentRenderer().render(shown, store: store)))
    }

    /// Mean absolute difference of red, green and blue, in levels.
    static func meanDifference(_ a: Pixels, _ b: Pixels, rows: Range<Int>? = nil, columns: Range<Int>? = nil) -> Double {
        var total = 0.0
        var count = 0
        for y in rows ?? 0..<a.height {
            for x in columns ?? 0..<a.width {
                let i = (y * a.width + x) * 4
                for c in 0..<3 { total += abs(Double(a.data[i + c]) - Double(b.data[i + c])) }
                count += 3
            }
        }
        return total / Double(max(count, 1))
    }

    static func luminance(_ p: Pixels, _ x: Int, _ y: Int) -> Double {
        let i = (y * p.width + x) * 4
        func lin(_ v: UInt8) -> Double {
            let c = Double(v) / 255
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * lin(p.data[i]) + 0.7152 * lin(p.data[i + 1]) + 0.0722 * lin(p.data[i + 2])
    }

    @Test("The light's ambience programs compile on this Mac")
    func compiles() throws {
        do {
            _ = try CIKernel.kernels(withMetalString: SceneAmbience.source)
        } catch {
            Issue.record("\(error)")
        }
        #expect(SceneAmbience.kernels != nil)
    }

    /// Not a check: with PHOTONZ_AMBIENCE_DUMP set to a folder, writes each
    /// effect's frames there to look at.
    @Test("Frames of each effect, for a person to look at", .enabled(if: ProcessInfo.processInfo.environment["PHOTONZ_AMBIENCE_DUMP"] != nil))
    func dump() throws {
        let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["PHOTONZ_AMBIENCE_DUMP"] ?? "/tmp")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let store = ImageStore()
        let looks: [(String, SceneLight, Double)] = [
            ("plain", SceneLight(), 0), ("window", SceneLight(window: 0.6), 0), ("window-lifted", SceneLight(window: 0.6), 120),
            ("shimmer", SceneLight(shimmer: 0.6), 0), ("bounce", SceneLight(bounce: 0.8), 0),
            ("haze", SceneLight(haze: 0.8), 0), ("all", SceneLight(window: 1, shimmer: 1, bounce: 1, haze: 1), 0),
        ]
        for (name, light, depth) in looks {
            for ms in [0, 1000, 2000] {
                var doc = Self.scene(light, store: store, cardDepth: depth)
                doc.light = light.shown(atMS: ms, cycleMS: 4000)
                let image = try #require(DocumentRenderer().render(doc, store: store))
                let url = folder.appendingPathComponent("\(name)-\(ms).png") as CFURL
                let dest = try #require(CGImageDestinationCreateWithURL(url, "public.png" as CFString, 1, nil))
                CGImageDestinationAddImage(dest, image, nil)
                CGImageDestinationFinalize(dest)
            }
        }
    }

    @Test("With no ambience a lit set draws exactly as it did")
    func nothingChanges() throws {
        let store = ImageStore()
        let plain = try Self.render(Self.scene(SceneLight(), store: store), atMS: 1500, store: store)
        let before = try Self.render(Self.scene(SceneLight(), store: store), atMS: 0, store: store)
        #expect(Self.meanDifference(plain, before) == 0)
    }

    @Test("Window light lays bright panes and dimmer gaps across the set, even on a flat picture")
    func windowPanes() throws {
        let store = ImageStore()
        let plain = try Self.render(Self.scene(SceneLight(), store: store), store: store)
        let lit = try Self.render(Self.scene(SceneLight(window: 0.6), store: store), store: store)
        var brighter = 0
        var darker = 0
        for y in stride(from: 4, to: 356, by: 6) {
            for x in stride(from: 4, to: 636, by: 6) {
                let d = Int(lit.red(x, y)) - Int(plain.red(x, y)) + Int(lit.data[(y * lit.width + x) * 4 + 2])
                    - Int(plain.data[(y * plain.width + x) * 4 + 2])
                if d > 6 { brighter += 1 }
                if d < -6 { darker += 1 }
            }
        }
        // Both the panes and the room around them read.
        #expect(brighter > 200)
        #expect(darker > 200)
    }

    @Test("A card lifted off the set catches the panes shifted toward the light")
    func bendsOverPieces() throws {
        let store = ImageStore()
        var light = SceneLight(window: 0.7)
        light.strength = 0
        // A mid-grey card, so neither the panes nor the room clip on it.
        let grey = "#9A9A9A"
        let flat = try Self.render(Self.scene(light, store: store, cardHex: grey), store: store)
        let lifted = try Self.render(Self.scene(light, store: store, cardDepth: 120, cardHex: grey), store: store)
        let plainLifted = try Self.render(Self.scene(SceneLight(strength: 0), store: store, cardDepth: 120,
                                                     cardHex: grey), store: store)
        let plainFlat = try Self.render(Self.scene(SceneLight(strength: 0), store: store, cardHex: grey), store: store)
        // The light's pattern on the card, less the card itself.
        var differs = 0.0
        var n = 0
        for y in stride(from: 110, to: 250, by: 3) {
            for x in stride(from: 160, to: 480, by: 3) where !(y > 130 && y < 230 && x > 190 && x < 470) {
                let a = Double(flat.red(x, y)) - Double(plainFlat.red(x, y))
                let b = Double(lifted.red(x, y)) - Double(plainLifted.red(x, y))
                differs += abs(a - b)
                n += 1
            }
        }
        #expect(differs / Double(n) > 1.5)
    }

    @Test("Shimmer drifts slowly: it moves over a second but never jumps between frames")
    func shimmerDrifts() throws {
        let store = ImageStore()
        let doc = Self.scene(SceneLight(shimmer: 0.6), store: store)
        let a = try Self.render(doc, atMS: 1000, store: store)
        let frame = try Self.render(doc, atMS: 1033, store: store)
        let second = try Self.render(doc, atMS: 2000, store: store)
        let overASecond = Self.meanDifference(a, second)
        let overAFrame = Self.meanDifference(a, frame)
        #expect(overASecond > 0.3)
        // No flicker: a frame apart is a small share of a second apart.
        #expect(overAFrame < overASecond * 0.35)
    }

    @Test("Bounce brings colour from what is near onto the set; haze lightens the edges, not the middle")
    func bounceAndHaze() throws {
        let store = ImageStore()
        let plain = try Self.render(Self.scene(SceneLight(), store: store), store: store)
        let bounced = try Self.render(Self.scene(SceneLight(bounce: 0.8), store: store), store: store)
        #expect(Self.meanDifference(plain, bounced) > 0.5)
        // Haze reads on a mid-toned set; with nothing in front of it, the
        // middle of the frame is still left clearer than its edges.
        let grey = try Self.render(Self.scene(SceneLight(), store: store, setHex: "#6E6880", card: false), store: store)
        let hazy = try Self.render(Self.scene(SceneLight(haze: 0.8), store: store, setHex: "#6E6880", card: false),
                                   atMS: 500, store: store)
        let middle = Self.meanDifference(grey, hazy, rows: 140..<220, columns: 220..<420)
        let edge = Self.meanDifference(grey, hazy, rows: 0..<60, columns: 0..<640)
        #expect(edge > middle * 1.5)
    }

    @Test("Every effect at full keeps the words on the card legible")
    func wordsStayLegible() throws {
        let store = ImageStore()
        let all = SceneLight(window: 1, shimmer: 1, bounce: 1, haze: 1)
        for ms in [0, 1300, 2700] {
            let p = try Self.render(Self.scene(all, store: store), atMS: ms, store: store)
            // The darkest ink of the words against the card round them.
            var ink = 1.0
            var card = 0.0
            for y in 140..<220 { for x in 200..<460 { ink = min(ink, Self.luminance(p, x, y)) } }
            for y in [100, 260] { for x in stride(from: 150, to: 490, by: 4) { card = max(card, Self.luminance(p, x, y)) } }
            let contrast = (card + 0.05) / (ink + 0.05)
            #expect(contrast > 7, "contrast \(contrast) at \(ms) ms")
        }
    }
}
