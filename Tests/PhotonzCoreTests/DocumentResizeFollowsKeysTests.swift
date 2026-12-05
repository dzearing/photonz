import CoreGraphics
import Foundation
import PhotonzCore
import Testing

/// Resize Image on a video: the same picture, bigger
/// (task `a-finished-edit-goes-out-at-4k-changing-a-video`).
///
/// An edit built at 1080p and resized to 4K has to come out as the 1080p
/// picture made twice as big at EVERY moment, not just at the moment nothing
/// moves. Until 2026-12-05 a resize multiplied each layer's box and nothing
/// else: a keyed move kept running between its 1080p places, so a recording
/// slid into the top-left quarter of the 4K frame, and type stayed the size
/// it was in a box twice as big.
@Suite("Resizing a video scales its keyed moves too")
struct DocumentResizeFollowsKeysTests {

    static let hd = CGSize(width: 1920, height: 1080)
    static let uhd = CGSize(width: 3840, height: 2160)
    /// Five moments across the edit: before, during and after each move.
    static let moments = [0, 1_500, 3_000, 6_200, 9_000]

    static func box(_ name: String, frame: CGRect, stroke: CGFloat = 0) -> Layer {
        Layer(name: name, content: .annotation(AnnotationContent(
            shape: .rectangle, strokeWidth: stroke, colorHex: "#FFFFFF",
            start: .zero, end: CGPoint(x: frame.width, y: frame.height), fillColorHex: "#3366FF")),
            frame: frame)
    }

    static func move(_ from: CGPoint, _ to: CGPoint, at start: Int = 1_000, for length: Int = 2_000) -> LayerMotion {
        LayerMotion(property: .position, from: .point(from), to: .point(to),
                    timing: MotionTiming(startMS: start, durationMS: length), curve: .linear, repeats: .once)
    }

    static func number(_ property: MotionProperty, _ from: Double, _ to: Double,
                       at start: Int = 5_000, for length: Int = 2_000) -> LayerMotion {
        LayerMotion(property: property, from: .number(from), to: .number(to),
                    timing: MotionTiming(startMS: start, durationMS: length), curve: .linear, repeats: .once)
    }

    /// A 1080p, ten second edit: a full-frame backdrop, a framed card that
    /// moves across and grows its corner, a title whose type grows, and a
    /// group with a keyed piece inside it.
    static func edit() -> PhotonzDocument {
        var backdrop = box("Backdrop", frame: CGRect(origin: .zero, size: hd))
        backdrop.time = LayerTime(inMS: 0, outMS: 10_000)

        var card = box("Card", frame: CGRect(x: 100, y: 100, width: 640, height: 360), stroke: 4)
        card.style.cornerRadius = 12
        card.style.shadows = [ShadowStyle(radius: 20, offset: CGSize(width: 0, height: 8))]
        card.time = LayerTime(inMS: 0, outMS: 10_000)
        card.motions = [
            move(CGPoint(x: 100, y: 100), CGPoint(x: 1_200, y: 640)),
            number(.cornerRadius, 12, 48),
            number(.scale, 100, 150),
        ]

        var title = Layer(name: "Title", content: .text(TextContent(
            string: "Ship it", fontName: "Helvetica", fontSize: 96, colorHex: "#FFFFFF")),
            frame: CGRect(x: 600, y: 80, width: 720, height: 140))
        title.time = LayerTime(inMS: 0, outMS: 10_000)
        title.motions = [number(.textSize, 96, 140), move(CGPoint(x: 600, y: 80), CGPoint(x: 600, y: 860), at: 6_000)]

        var dot = box("Dot", frame: CGRect(x: 10, y: 10, width: 40, height: 40))
        dot.motions = [move(CGPoint(x: 10, y: 10), CGPoint(x: 300, y: 120), at: 2_000)]
        var group = Layer(name: "Badge", content: .group(GroupContent(children: [dot])),
                          frame: CGRect(x: 1_400, y: 700, width: 400, height: 200))
        group.time = LayerTime(inMS: 0, outMS: 10_000)

        var doc = PhotonzDocument(canvasSize: hd)
        doc.layers = [backdrop, card, title, group]
        doc.durationMS = 10_000
        return doc
    }

    static func named(_ doc: PhotonzDocument, _ name: String) -> Layer? {
        func find(_ list: [Layer]) -> Layer? {
            for layer in list {
                if layer.name == name { return layer }
                if let hit = find(layer.children) { return hit }
            }
            return nil
        }
        return find(doc.layers)
    }

    static func text(_ layer: Layer?) -> TextContent? {
        if case .text(let text)? = layer?.content { return text }
        return nil
    }

    static func close(_ a: CGRect, _ b: CGRect, within tolerance: CGFloat = 0.5) -> Bool {
        abs(a.minX - b.minX) <= tolerance && abs(a.minY - b.minY) <= tolerance
            && abs(a.width - b.width) <= tolerance && abs(a.height - b.height) <= tolerance
    }

    static func doubled(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX * 2, y: r.minY * 2, width: r.width * 2, height: r.height * 2)
    }

    @Test("At every moment, every box in the 4K edit is the 1080p box doubled, moving ones included")
    func everyBoxDoubles() throws {
        let before = Self.edit()
        var after = before
        after.resize(to: Self.uhd)
        #expect(after.canvasSize == Self.uhd)
        for ms in Self.moments {
            let small = before.drawn(atTimeMS: ms), big = after.drawn(atTimeMS: ms)
            for name in ["Backdrop", "Card", "Title", "Badge", "Dot"] {
                let a = try #require(Self.named(small, name)), b = try #require(Self.named(big, name))
                #expect(Self.close(b.frame, Self.doubled(a.frame)),
                        "\(name) at \(ms)ms: \(b.frame) is not \(Self.doubled(a.frame))")
            }
        }
    }

    @Test("Type, lines, corners and shadows are drawn twice as big, keyed or not")
    func lengthsDouble() throws {
        let before = Self.edit()
        var after = before
        after.resize(to: Self.uhd)
        for ms in Self.moments {
            let small = before.drawn(atTimeMS: ms), big = after.drawn(atTimeMS: ms)
            let titleA = try #require(Self.text(Self.named(small, "Title")))
            let titleB = try #require(Self.text(Self.named(big, "Title")))
            #expect(abs(titleB.fontSize - titleA.fontSize * 2) < 0.01, "type at \(ms)ms")
            let cardA = try #require(Self.named(small, "Card")), cardB = try #require(Self.named(big, "Card"))
            #expect(abs(cardB.style.cornerRadius - cardA.style.cornerRadius * 2) < 0.01, "corner at \(ms)ms")
            #expect(abs((cardB.style.shadow?.radius ?? 0) - (cardA.style.shadow?.radius ?? 0) * 2) < 0.01)
            #expect(abs((cardB.style.shadow?.offset.height ?? 0) - (cardA.style.shadow?.offset.height ?? 0) * 2) < 0.01)
            if case .annotation(let a) = cardA.content, case .annotation(let b) = cardB.content {
                #expect(abs(b.strokeWidth - a.strokeWidth * 2) < 0.01)
            } else {
                Issue.record("the card is not a shape any more")
            }
        }
    }

    @Test("A resize that changes the shape stretches places along each side and keeps type inside")
    func aStretchMovesAlongEachSide() throws {
        let before = Self.edit()
        var after = before
        let wide = CGSize(width: 3840, height: 1080)
        after.resize(to: wide)
        for ms in Self.moments {
            let a = try #require(Self.named(before.drawn(atTimeMS: ms), "Card"))
            let b = try #require(Self.named(after.drawn(atTimeMS: ms), "Card"))
            let stretched = CGRect(x: a.frame.minX * 2, y: a.frame.minY, width: a.frame.width * 2, height: a.frame.height)
            #expect(Self.close(b.frame, stretched), "card at \(ms)ms: \(b.frame) is not \(stretched)")
            let typeA = try #require(Self.text(Self.named(before.drawn(atTimeMS: ms), "Title")))
            let typeB = try #require(Self.text(Self.named(after.drawn(atTimeMS: ms), "Title")))
            // Type grows only as much as the side that grew least, so a line
            // that fitted its box still fits it.
            #expect(abs(typeB.fontSize - typeA.fontSize) < 0.01)
        }
    }

    @Test("Captions keep their place and size, and the camera's move scales with the frame")
    func captionsAndCamera() throws {
        var doc = Self.edit()
        doc.captionLook = CaptionLook(preset: .caption, fontSize: 48)
        var group = GroupContent(children: [])
        group.captionsHome = CGRect(x: 200, y: 900, width: 1520, height: 120)
        group.captionLook = CaptionLook(preset: .caption, fontSize: 40)
        doc.layers.append(Layer(name: "Captions", content: .group(group),
                                frame: CGRect(x: 200, y: 900, width: 1520, height: 120)))
        doc.camera = SceneCamera(perspective: 40, depth: 100, x: 30, y: -20)
        doc.resize(to: Self.uhd)
        #expect(doc.captionLook?.fontSize == 96)
        let home = try #require(Self.named(doc, "Captions")?.group)
        #expect(home.captionsHome == CGRect(x: 400, y: 1_800, width: 3_040, height: 240))
        #expect(home.captionLook?.fontSize == 80)
        #expect(doc.camera?.x == 60)
        #expect(doc.camera?.y == -40)
        #expect(doc.camera?.depth == 200)
    }

    @Test("A resize and back again is the edit it started as")
    func thereAndBack() throws {
        let start = Self.edit()
        var doc = start
        doc.resize(to: Self.uhd)
        doc.resize(to: Self.hd)
        for ms in Self.moments {
            for name in ["Card", "Title", "Dot"] {
                let a = try #require(Self.named(start.drawn(atTimeMS: ms), name))
                let b = try #require(Self.named(doc.drawn(atTimeMS: ms), name))
                #expect(Self.close(a.frame, b.frame, within: 0.01))
            }
        }
    }
}
