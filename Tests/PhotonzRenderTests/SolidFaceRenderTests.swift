import CoreGraphics
import Foundation
import Testing
import simd
import PhotonzCore
@testable import PhotonzRender

/// Words put on a solid's face are drawn as part of it
/// (`words-and-pictures-put-on-a-3d-pane-stay-on-it-t`): under a real light
/// they shine on the face, the glass round them stays glass, and moving the
/// solid alone carries them. `PHOTONZ_SOLID_DUMP=<folder>` writes the scenes.
@Suite("Words on a solid's face", .serialized, .filmFrameLight)
struct SolidFaceRenderTests {

    static let canvas = SolidPrimitiveRenderTests.canvas

    /// A pane standing at `frame`, in `material`, with bright green words
    /// over its upper half shown on `face` (none with nil).
    static func scene(frame: CGRect, material: NaturalMaterial, face: String?, store: ImageStore,
                      real: Bool = true) throws -> PhotonzDocument {
        let solid = SolidPrimitive(kind: .box, colorHex: material == .clearGlass ? "#D6E6EE" : "#26282C",
                                   depth: 0.08, roundness: 0.2, height: Double(frame.height / frame.width))
        var pane = try SolidPrimitiveRenderTests.layer(solid, frame: frame, material: material, store: store,
                                                       name: "Pane")
        pane.turn3D = LayerTurn3D(rotationY: -12, depth: 40)
        let words = Layer(name: "Words", content: .text(TextContent(string: "OK OK", fontName: "SF Pro",
                                                                     fontSize: 96, colorHex: "#40FF70",
                                                                     weight: .bold)),
                          frame: CGRect(x: frame.minX + 30, y: frame.minY + 20, width: frame.width - 60, height: 120))
        var document = real ? SolidPrimitiveRenderTests.studio([pane, words], environment: .studio)
            : PhotonzDocument(canvasSize: canvas, layers: [RealLightDocumentTests.rect(
                CGRect(origin: .zero, size: canvas), fill: "#CFC8BE", name: "Set"), pane, words])
        if real { document.light?.altitude = 30 }
        if let face {
            _ = try document.agentSetModel(AgentModelScreenCall(layer: pane.id.uuidString, surface: face,
                                                                show: words.id.uuidString)).get()
        }
        return document
    }

    /// How green the patch at canvas point `p` is: green over the larger of red and blue.
    static func green(_ image: CGImage, at p: CGPoint) -> Double {
        let (r, g, b) = SolidPrimitiveRenderTests.rgb(image, at: CGPoint(x: p.x / canvas.width, y: p.y / canvas.height))
        return g - max(r, b)
    }

    /// The middle of the green ink in `image`, in canvas points; nil where none.
    static func greenMiddle(_ image: CGImage) -> CGPoint? {
        let w = image.width, h = image.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        bytes.withUnsafeMutableBytes { raw in
            CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?
                .draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        var sx = 0.0, sy = 0.0, n = 0.0
        for y in 0..<h {
            for x in 0..<w {
                let i = (y * w + x) * 4
                let r = Double(bytes[i]), g = Double(bytes[i + 1]), b = Double(bytes[i + 2])
                if g > 120, g > r * 1.6, g > b * 1.4 { sx += Double(x); sy += Double(y); n += 1 }
            }
        }
        guard n > 50 else { return nil }
        return CGPoint(x: sx / n * canvas.width / Double(w), y: sy / n * canvas.height / Double(h))
    }

    @Test func wordsOnTheFrontShineOnItAndNowhereElse() throws {
        let store = ImageStore()
        let frame = CGRect(x: 440, y: 200, width: 420, height: 340)
        let renderer = DocumentRenderer(forStills: true)
        let on = try Self.scene(frame: frame, material: .rubber, face: "Front", store: store)
        let image = try #require(renderer.render(on, store: store))
        SolidPrimitiveRenderTests.write(image, "face-front-words")
        let middle = try #require(Self.greenMiddle(image), "the words shine on the face")
        // On the solid's upper half, where they were laid.
        #expect(frame.insetBy(dx: -20, dy: -20).contains(middle))
        #expect(middle.y < frame.midY)
        // The words are no longer drawn beside it as a card of their own:
        // with them on the back instead, the front shows none.
        let back = try Self.scene(frame: frame, material: .rubber, face: "Back", store: store)
        let behind = try #require(renderer.render(back, store: store))
        SolidPrimitiveRenderTests.write(behind, "face-back-words")
        #expect(Self.greenMiddle(behind) == nil, "words on the back are hidden by the solid from in front")
    }

    @Test func moving_theSolidAloneCarriesTheWords() throws {
        let store = ImageStore()
        let renderer = DocumentRenderer(forStills: true)
        let frame = CGRect(x: 300, y: 200, width: 420, height: 340)
        var document = try Self.scene(frame: frame, material: .rubber, face: "Front", store: store)
        let firstImage = try #require(renderer.render(document, store: store))
        let first = try #require(Self.greenMiddle(firstImage))
        // Only the solid moves: 300 points right and 40 nearer the eye.
        let pane = try #require(document.layers.first { $0.name == "Pane" })
        document.updateLayer(id: pane.id) {
            $0.frame = $0.frame.offsetBy(dx: 300, dy: 0)
            $0.turn3D?.depth = 80
        }
        let moved = try #require(renderer.render(document, store: store))
        SolidPrimitiveRenderTests.write(moved, "face-front-moved")
        let second = try #require(Self.greenMiddle(moved), "the words went with it")
        #expect(second.x - first.x > 250, "carried right with the solid: \(first) to \(second)")
        let movedFrame = frame.offsetBy(dx: 300, dy: 0)
        #expect(movedFrame.insetBy(dx: -40, dy: -40).contains(second))
    }

    @Test func glassRoundTheWordsStaysGlass() throws {
        let store = ImageStore()
        let renderer = DocumentRenderer(forStills: true)
        let frame = CGRect(x: 440, y: 200, width: 420, height: 340)
        let with = try #require(renderer.render(try Self.scene(frame: frame, material: .clearGlass, face: "Front",
                                                               store: store), store: store))
        SolidPrimitiveRenderTests.write(with, "face-glass-words")
        let bare = try #require(renderer.render(try Self.scene(frame: frame, material: .clearGlass, face: nil,
                                                               store: store), store: store))
        #expect(Self.greenMiddle(with) != nil, "the words shine on the glass")
        // Low on the pane, below the words: the same glass with or without them.
        let below = CGPoint(x: frame.midX, y: frame.maxY - 60)
        let a = SolidPrimitiveRenderTests.rgb(with, at: CGPoint(x: below.x / Self.canvas.width,
                                                                 y: below.y / Self.canvas.height))
        let b = SolidPrimitiveRenderTests.rgb(bare, at: CGPoint(x: below.x / Self.canvas.width,
                                                                 y: below.y / Self.canvas.height))
        #expect(abs(a.0 - b.0) < 0.06 && abs(a.1 - b.1) < 0.06 && abs(a.2 - b.2) < 0.06,
                "glass below the words is unchanged: \(a) against \(b)")
    }

    /// Inside the sheet, between and beside the letters, the face is the
    /// face: a ray through a clear part of the sheet goes on to the glass a
    /// hair under it, not past it (a dark box stood behind every terminal's
    /// words on the Lamplighter panes, 2026-12-10).
    @Test func glassBesideTheLettersOnTheSheetStaysGlass() throws {
        let store = ImageStore()
        let renderer = DocumentRenderer(forStills: true)
        let frame = CGRect(x: 440, y: 200, width: 420, height: 340)
        let with = try #require(renderer.render(try Self.scene(frame: frame, material: .clearGlass, face: "Front",
                                                               store: store), store: store))
        let bare = try #require(renderer.render(try Self.scene(frame: frame, material: .clearGlass, face: nil,
                                                               store: store), store: store))
        SolidPrimitiveRenderTests.write(with, "face-glass-beside-letters")
        // The words' box runs from 30 to 30 from the pane's sides; "OK OK"
        // ends well short of its right end, and its top is clear above the
        // capitals.
        for point in [CGPoint(x: frame.maxX - 48, y: frame.minY + 80),
                      CGPoint(x: frame.maxX - 70, y: frame.minY + 30)] {
            let share = CGPoint(x: point.x / Self.canvas.width, y: point.y / Self.canvas.height)
            let a = SolidPrimitiveRenderTests.rgb(with, at: share)
            let b = SolidPrimitiveRenderTests.rgb(bare, at: share)
            #expect(abs(a.0 - b.0) < 0.05 && abs(a.1 - b.1) < 0.05 && abs(a.2 - b.2) < 0.05,
                    "glass at \(point) on the sheet's clear part: \(a) against \(b)")
        }
    }

    /// One pane standing on another (the second comes out of the first on
    /// its command): the front one's blank sheet a hair in front of the back
    /// one's words lets them through. With the ray sent on past everything
    /// within a millimetre, only a sliver of the words showed.
    @Test func wordsUnderAnotherPanesBlankSheetStillShow() throws {
        let store = ImageStore()
        let renderer = DocumentRenderer(forStills: true)
        let frame = CGRect(x: 440, y: 200, width: 420, height: 340)
        let alone = try Self.scene(frame: frame, material: .clearGlass, face: "Front", store: store)
        var document = alone
        let pane = try #require(document.layers.first { $0.name == "Pane" })
        var other = pane.duplicated(offsetBy: CGPoint(x: 5, y: 0))
        other.name = "Pane 2"
        // A hair nearer the eye, as the Lamplighter's second pane stood.
        other.turn3D?.depth = (pane.turn3D?.depth ?? 0) - 0.05
        other.model?.screens = nil
        var blank = try #require(document.layers.first { $0.name == "Words" }).duplicated(offsetBy: CGPoint(x: 5, y: 0))
        blank.name = "Words 2"
        blank.style.opacity = 0
        blank.isVisible = true
        document.layers.append(other)
        document.layers.append(blank)
        _ = try document.agentSetModel(AgentModelScreenCall(layer: other.id.uuidString, surface: "Front",
                                                            show: blank.id.uuidString)).get()
        let image = try #require(renderer.render(document, store: store))
        SolidPrimitiveRenderTests.write(image, "face-words-under-a-blank-sheet")
        let single = try #require(renderer.render(alone, store: store))
        let count = { (picture: CGImage) -> Int in
            var n = 0
            for y in stride(from: frame.minY + 20, to: frame.minY + 140, by: 4) {
                for x in stride(from: frame.minX + 30, to: frame.maxX - 30, by: 4)
                where Self.green(picture, at: CGPoint(x: x, y: y)) > 0.25 { n += 1 }
            }
            return n
        }
        let under = count(image), plain = count(single)
        #expect(plain > 20)
        #expect(Double(under) > Double(plain) * 0.7, "words under the blank sheet: \(under) green spots against \(plain)")
    }

    @Test func withoutARealLightTheWordsAreOnTheFaceToo() throws {
        let store = ImageStore()
        let renderer = DocumentRenderer(forStills: true)
        let frame = CGRect(x: 440, y: 200, width: 420, height: 340)
        let document = try Self.scene(frame: frame, material: .rubber, face: "Front", store: store, real: false)
        let image = try #require(renderer.render(document, store: store))
        SolidPrimitiveRenderTests.write(image, "face-unlit-words")
        let middle = try #require(Self.greenMiddle(image), "the words are drawn on the face")
        #expect(frame.insetBy(dx: -20, dy: -20).contains(middle) && middle.y < frame.midY)
    }

    /// A layer drawn alone comes back as big as the canvas; its sheet is cut
    /// to the words' own box, or each pane showed a stretched slice of the
    /// whole canvas and the huge sheets shaded the room (Lamplighter, 2026-12-10).
    @Test func aSheetIsAsBigAsTheWordsNotTheCanvas() throws {
        let store = ImageStore()
        let renderer = DocumentRenderer(forStills: true)
        let frame = CGRect(x: 100, y: 600, width: 300, height: 250)
        let document = try Self.scene(frame: frame, material: .clearGlass, face: "Front", store: store)
        let pane = try #require(document.layers.first { $0.name == "Pane" })
        let words = try #require(document.layers.first { $0.name == "Words" })
        let sheets = DocumentRenderer.faceSheets(of: pane, in: document) { renderer.facePicture($0, in: document, store: store) }
        let sheet = try #require(sheets.first)
        let area = try #require(pane.model?.screens?.first?.area)
        #expect(sheet.rect.width < area.width * 1.3 && sheet.rect.height < area.height * 1.6,
                "the sheet \(sheet.rect) is about the words' own place \(area)")
        #expect(sheet.rect.minX > -0.2 && sheet.rect.maxX < 1.2)
        #expect(sheet.picture.width < Int(words.frame.width * 1.5))
    }

    /// A screenshot added to a video fills the canvas. Shown on a small
    /// pane's front it kept that size, so its sheet hung past the pane and
    /// through the floor (Lamplighter pass 7, 2026-12-12). Fitted onto the
    /// face, the lit solid is exactly as big as the pane, set_model's place
    /// and an older document's overhanging place alike.
    @Test func aScreenshotFillingTheCanvasIsFittedOntoAPanesFace() throws {
        let store = ImageStore()
        let renderer = DocumentRenderer(forStills: true)
        let frame = CGRect(x: 400, y: 380, width: 458, height: 250)
        var document = try Self.scene(frame: frame, material: .clearGlass, face: nil, store: store)
        let ref = store.register(ModelRenderTests.solid(1280, 700, red: 0.2, green: 0.9, blue: 0.4))
        let shot = Layer(name: "Shot", content: .image(ref), frame: CGRect(x: 0, y: 10, width: 1280, height: 700))
        document.layers.append(shot)
        let paneID = try #require(document.layers.first { $0.name == "Pane" }?.id)
        _ = try document.agentSetModel(AgentModelScreenCall(layer: paneID.uuidString, surface: "Front",
                                                            show: shot.id.uuidString)).get()
        let paneLayer = try #require(document.layer(id: paneID))
        let bare = try #require(renderer.litMesh(for: paneLayer, in: document, store: store))
        func check(_ document: PhotonzDocument, _ label: String) throws {
            let pane = try #require(document.layer(id: paneID))
            let sheets = DocumentRenderer.faceSheets(of: pane, in: document) { renderer.facePicture($0, in: document, store: store) }
            let sheet = try #require(sheets.first, "\(label): a sheet")
            #expect(sheet.rect.minX >= -1e-6 && sheet.rect.minY >= -1e-6 && sheet.rect.maxX <= 1 + 1e-6
                    && sheet.rect.maxY <= 1 + 1e-6, "\(label): the sheet \(sheet.rect) is on the face")
            let perUnit = Double(frame.width) / Double(bare.extent.x)
            let carried = bare.carrying(sheets, unitsPerPoint: 1 / perUnit)
            // Every corner of the sheet is within the pane's own body.
            var lo = SIMD3<Float>(repeating: .infinity), hi = SIMD3<Float>(repeating: -.infinity)
            for p in bare.positions { lo = simd_min(lo, p); hi = simd_max(hi, p) }
            let slack = (hi - lo) * 0.02
            let outside = carried.positions.filter {
                $0.x < lo.x - slack.x || $0.x > hi.x + slack.x || $0.y < lo.y - slack.y || $0.y > hi.y + slack.y
            }
            #expect(outside.isEmpty, "\(label): \(outside.count) corners hang past the pane, the lowest at \(outside.map(\.y).min() ?? 0) under its foot at \(lo.y)")
        }
        try check(document, "set_model")
        // As a document saved before 2026-12-12 holds it: the place it overhung.
        var older = document
        older.updateLayer(id: paneID) { layer in
            layer.model?.screens = [ModelScreen(material: "Front", source: shot.id,
                                                area: PhotonzDocument.unkeptArea(of: shot.frame, over: frame))]
        }
        try check(older, "an older document")
    }
}

extension PhotonzDocument {
    /// Where `source` lay over the box `box` as shares of it, overhang and all.
    static func unkeptArea(of source: CGRect, over box: CGRect) -> CGRect {
        CGRect(x: (source.minX - box.minX) / box.width, y: (source.minY - box.minY) / box.height,
               width: source.width / box.width, height: source.height / box.height)
    }
}
