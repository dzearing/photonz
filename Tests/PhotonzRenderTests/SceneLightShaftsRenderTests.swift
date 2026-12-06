import CoreGraphics
import CoreImage
import ImageIO
import Foundation
import Testing
import PhotonzCore
@testable import PhotonzRender

/// Light shafts from the scene light (`light-shafts-and-lens-effects-drawn-
/// per-pixel-go`): rays from where the light stands, cut by the pieces.
///
/// The bar: a piece standing in the shafts leaves a darker gap in them behind
/// it (away from the light), against the rays beside it at the same distance
/// from the light, and the gap follows the piece when it moves. The Light
/// Rays backdrop it replaces for this job draws its rays behind everything,
/// so nothing leaves a gap in them: its gap is nought.
@Suite("Scene light shafts rendering")
struct SceneLightShaftsRenderTests {

    typealias Pixels = SceneLightRenderTests.Pixels

    static let size = CGSize(width: 640, height: 360)

    /// A dark set filling the frame and one card in the light's way. The
    /// light comes from straight above (angle 90), so its shafts fall down
    /// the frame and the card's gap is under it.
    static func scene(_ light: SceneLight?, cardX: CGFloat = 260, card showsCard: Bool = true,
                      words: Bool = false) -> PhotonzDocument {
        let setHex = "#16121F"
        let set = Layer(name: "Set", content: .annotation(AnnotationContent(
            shape: .rectangle, strokeWidth: 0, colorHex: setHex, start: .zero,
            end: CGPoint(x: size.width, y: size.height), fillColorHex: setHex)),
            frame: CGRect(origin: .zero, size: size))
        let card = Layer(name: "Card", content: .annotation(AnnotationContent(
            shape: .rectangle, strokeWidth: 0, colorHex: "#2A2540", start: .zero,
            end: CGPoint(x: 120, y: 60), fillColorHex: "#2A2540")),
            frame: CGRect(x: cardX, y: 60, width: 120, height: 60))
        var layers = showsCard ? [set, card] : [set]
        if words {
            layers.append(Layer(name: "Words", content: .text(TextContent(string: "Ship", fontSize: 40,
                                                                          colorHex: "#FFFFFF")),
                                frame: CGRect(x: cardX + 10, y: 64, width: 100, height: 50)))
        }
        var doc = PhotonzDocument(canvasSize: size, layers: layers)
        doc.durationMS = 4000
        doc.light = light
        return doc
    }

    static let overhead = SceneLight(angle: 90, altitude: 60, shafts: 0.8)

    static func render(_ doc: PhotonzDocument, atMS ms: Int = 0) throws -> Pixels {
        var shown = doc
        shown.light = doc.light?.shown(atMS: ms, cycleMS: max(1, doc.documentDurationMS))
        return Pixels(try #require(DocumentRenderer().render(shown, store: ImageStore())))
    }

    /// Mean luminance (0 to 1, linear) of a box of the frame.
    static func mean(_ p: Pixels, _ box: CGRect) -> Double {
        var total = 0.0
        var count = 0
        for y in Int(box.minY)..<Int(box.maxY) {
            for x in Int(box.minX)..<Int(box.maxX) {
                total += SceneAmbienceRenderTests.luminance(p, x, y)
                count += 1
            }
        }
        return total / Double(max(count, 1))
    }

    /// The strip straight under a card at `cardX` (the light is overhead),
    /// a little below it.
    static func under(_ cardX: CGFloat) -> CGRect { CGRect(x: cardX + 30, y: 150, width: 60, height: 60) }

    /// The light the shafts add in `box`: lit against the same frame unlit.
    static func added(_ lit: Pixels, _ plain: Pixels, _ box: CGRect) -> Double {
        mean(lit, box) - mean(plain, box)
    }

    /// How much of the shafts' light a card takes out of the strip under
    /// it: the light the shafts add there with the card, against what they
    /// add there with no card (the beams are uneven, so the same place is
    /// the only fair comparison).
    static func gap(withCard: Double, without: Double) -> Double {
        guard without > 0 else { return 0 }
        return 1 - withCard / without
    }

    @Test("The shaft programs compile on this Mac")
    func compiles() throws {
        do {
            _ = try CIKernel.kernels(withMetalString: LightShafts.source)
        } catch {
            Issue.record("\(error)")
        }
        #expect(LightShafts.kernels != nil)
    }

    /// Not a check: with PHOTONZ_SHAFTS_DUMP set to a folder, writes frames
    /// to look at.
    @Test("Frames of the shafts, for a person to look at",
          .enabled(if: ProcessInfo.processInfo.environment["PHOTONZ_SHAFTS_DUMP"] != nil))
    func dump() throws {
        let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["PHOTONZ_SHAFTS_DUMP"] ?? "/tmp")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let looks: [(String, SceneLight)] = [
            ("overhead", Self.overhead),
            ("top-left", SceneLight(angle: 120, altitude: 45, shafts: 0.8)),
            ("low-right", SceneLight(angle: 20, altitude: 15, shafts: 0.8, shaftColorHex: "#C8DCFF")),
            ("short", SceneLight(angle: 90, altitude: 60, shafts: 0.8, shaftLength: 0.3)),
            ("hazy", SceneLight(angle: 90, altitude: 60, haze: 0.6, shafts: 0.8)),
        ]
        for (name, light) in looks {
            for ms in [0, 2000] {
                let doc = Self.scene(light, words: true)
                var shown = doc
                shown.light = light.shown(atMS: ms, cycleMS: 4000)
                let image = try #require(DocumentRenderer().render(shown, store: ImageStore()))
                let url = folder.appendingPathComponent("\(name)-\(ms).png") as CFURL
                let dest = try #require(CGImageDestinationCreateWithURL(url, "public.png" as CFString, 1, nil))
                CGImageDestinationAddImage(dest, image, nil)
                CGImageDestinationFinalize(dest)
            }
        }
    }

    @Test("With no shafts a lit set draws exactly as it did")
    func nothingChanges() throws {
        let lit = try Self.render(Self.scene(SceneLight()))
        let none = try Self.render(Self.scene(SceneLight(shafts: 0, shaftLength: 0.3)))
        #expect(SceneAmbienceRenderTests.meanDifference(lit, none) == 0)
    }

    @Test("Shafts light the set, brightest toward the light")
    func lightTheSet() throws {
        let plain = try Self.render(Self.scene(SceneLight(angle: 90), card: false))
        let lit = try Self.render(Self.scene(Self.overhead, card: false))
        let top = CGRect(x: 40, y: 10, width: 560, height: 40)
        let bottom = CGRect(x: 40, y: 310, width: 560, height: 40)
        let topAdded = Self.mean(lit, top) - Self.mean(plain, top)
        let bottomAdded = Self.mean(lit, bottom) - Self.mean(plain, bottom)
        print("shafts: added top \(topAdded), bottom \(bottomAdded)")
        #expect(topAdded > 0.02)
        #expect(bottomAdded > 0)
        #expect(topAdded > bottomAdded)
    }

    @Test("A piece in the shafts leaves a darker gap behind it, and the gap follows it")
    func pieceCutsAGap() throws {
        let unlit = SceneLight(angle: 90)
        let empty = try Self.render(Self.scene(Self.overhead, card: false))
        let emptyPlain = try Self.render(Self.scene(unlit, card: false))
        let here = try Self.render(Self.scene(Self.overhead))
        let herePlain = try Self.render(Self.scene(unlit))
        let there = try Self.render(Self.scene(Self.overhead, cardX: 410))
        let therePlain = try Self.render(Self.scene(unlit, cardX: 410))
        let at260 = Self.under(260)
        let at410 = Self.under(410)
        let open260 = Self.added(empty, emptyPlain, at260)
        let open410 = Self.added(empty, emptyPlain, at410)
        let gapHere = Self.gap(withCard: Self.added(here, herePlain, at260), without: open260)
        // Moved 150 points right, the gap is under it there...
        let gapThere = Self.gap(withCard: Self.added(there, therePlain, at410), without: open410)
        // ...and where it was is lit again.
        let left = Self.gap(withCard: Self.added(there, therePlain, at260), without: open260)
        print("shafts gap: here \(gapHere), moved \(gapThere), where it was \(left)")
        #expect(gapHere > Self.gapBar)
        #expect(gapThere > Self.gapBar)
        #expect(abs(left) < 0.1)
    }

    /// The share of the shafts' light a piece takes out of the gap behind
    /// it. Set on 2026-12-06 from measurement: the shafts take 0.65 under
    /// the card and 0.58 with it moved; the Light Rays backdrop, the before,
    /// takes nought (`lightRaysLeaveNoGap`).
    static let gapBar = 0.4

    @Test("The before: the Light Rays backdrop leaves no gap behind a piece, so it fails the bar")
    func lightRaysLeaveNoGap() throws {
        let rays = LiveBackdropRenderTests.paint(.lightRays)
        func scene(card: Bool) -> PhotonzDocument {
            var doc = LiveBackdropRenderTests.document(rays, size: Self.size)
            if card { doc.layers.append(Self.scene(nil).layers[1]) }
            return doc
        }
        let plain = Self.scene(nil, card: false)
        let none = try Self.render(plain)
        let without = try Self.render(scene(card: false))
        let with = try Self.render(scene(card: true))
        let strip = Self.under(260)
        let gap = Self.gap(withCard: Self.added(with, none, strip), without: Self.added(without, none, strip))
        print("light rays backdrop gap: \(gap)")
        #expect(gap < Self.gapBar)
    }

    @Test("Words on a piece in the shafts keep their contrast")
    func wordsStayLegible() throws {
        let plain = try Self.render(Self.scene(SceneLight(angle: 90), words: true))
        let lit = try Self.render(Self.scene(Self.overhead, words: true))
        // The card's face, beside the words: lifted only a little.
        let face = CGRect(x: 262, y: 112, width: 116, height: 6)
        let lifted = Self.mean(lit, face) - Self.mean(plain, face)
        print("shafts: card face lifted \(lifted)")
        #expect(lifted < 0.03)
    }
}
