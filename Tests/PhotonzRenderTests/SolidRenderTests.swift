import CoreGraphics
import Foundation
import PhotonzCore
import Testing
@testable import PhotonzRender

/// Words and shapes extruded into solids, drawn by the model renderer
/// (`SolidExtruder.swift`, `3d-models-as-layers-a-real-object-in-the-scene-l`
/// pass 2).
@Suite("Extruded solids are drawn as blocks", .serialized)
struct SolidRenderTests {

    typealias Pixels = SceneLightRenderTests.Pixels

    func green(_ px: Pixels, _ x: Int, _ y: Int) -> Int { Int(px.data[(y * px.width + x) * 4 + 1]) }
    func blue(_ px: Pixels, _ x: Int, _ y: Int) -> Int { Int(px.data[(y * px.width + x) * 4 + 2]) }

    /// A 200 x 200 picture: a ring (clear in the middle and round it), its
    /// top half red and its bottom half blue, or left red and right blue.
    static func ring(across: Bool = false) -> CGImage {
        let side = 200
        let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        // Core Graphics counts up from the bottom.
        context.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
        context.fill(across ? CGRect(x: 100, y: 0, width: 100, height: 200) : CGRect(x: 0, y: 0, width: 200, height: 100))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(across ? CGRect(x: 0, y: 0, width: 100, height: 200) : CGRect(x: 0, y: 100, width: 200, height: 100))
        // Cut to a ring: clear outside the outer circle and inside the inner.
        context.setBlendMode(.clear)
        let outer = CGMutablePath()
        outer.addRect(CGRect(x: 0, y: 0, width: 200, height: 200))
        outer.addEllipse(in: CGRect(x: 10, y: 10, width: 180, height: 180))
        context.addPath(outer)
        context.fillPath(using: .evenOdd)
        context.fillEllipse(in: CGRect(x: 60, y: 60, width: 80, height: 80))
        return context.makeImage()!
    }

    /// A 600 x 400 canvas with a white card behind and a ring picture in a
    /// 200 x 200 box in its middle, extruded `depth` points.
    static func document(store: ImageStore, depth: Double? = 40, turn: LayerTurn3D? = nil, across: Bool = false,
                         finish: ExtrusionFinish = .matte, back: Bool = false) -> (PhotonzDocument, Layer) {
        var layer = Layer(name: "Ring", content: .image(store.register(ring(across: across))),
                          frame: CGRect(x: 200, y: 100, width: 200, height: 200))
        layer.extrusion = depth.map { Extrusion(depth: $0, bevel: 0, finish: finish) }
        layer.turn3D = turn
        var layers = [layer]
        if back {
            let white = ModelRenderTests.solid(600, 400, red: 1, green: 1, blue: 1)
            layers.insert(Layer(name: "Back", content: .image(store.register(white)),
                                frame: CGRect(x: 0, y: 0, width: 600, height: 400)), at: 0)
        }
        var doc = PhotonzDocument(canvasSize: CGSize(width: 600, height: 400), layers: layers)
        doc.light = SceneLight(angle: 120, altitude: 50)
        return (doc, layer)
    }

    static func draw(_ doc: PhotonzDocument, _ store: ImageStore) throws -> Pixels {
        Pixels(try #require(DocumentRenderer().render(doc, store: store)))
    }

    func coverage(_ px: Pixels) -> (count: Int, minX: Int, maxX: Int) {
        var count = 0, minX = Int.max, maxX = Int.min
        for y in 0..<px.height { for x in 0..<px.width where px.alpha(x, y) > 128 {
            count += 1; minX = min(minX, x); maxX = max(maxX, x)
        } }
        return (count, minX, maxX)
    }

    @Test("Square on, the block covers the ring and not its hole, and wears its picture the right way up")
    func squareOn() throws {
        let store = ImageStore()
        let (doc, _) = Self.document(store: store)
        let px = try Self.draw(doc, store)
        // On the ring, top and bottom.
        #expect(px.alpha(300, 120) == 255)
        #expect(px.alpha(300, 280) == 255)
        // The hole and the corners stay clear.
        #expect(px.alpha(300, 200) == 0)
        #expect(px.alpha(205, 105) == 0)
        #expect(px.alpha(20, 20) == 0)
        // Top red, bottom blue, as the picture is.
        #expect(px.red(300, 120) > blue(px, 300, 120) + 60, "top \(px.red(300, 120)) \(blue(px, 300, 120))")
        #expect(blue(px, 300, 280) > px.red(300, 280) + 60, "bottom \(px.red(300, 280)) \(blue(px, 300, 280))")
    }

    @Test("Left stays left: a picture red on its left wears red on the block's left")
    func leftStaysLeft() throws {
        let store = ImageStore()
        let (doc, _) = Self.document(store: store, across: true)
        let px = try Self.draw(doc, store)
        #expect(px.red(220, 200) > blue(px, 220, 200) + 60)
        #expect(blue(px, 380, 200) > px.red(380, 200) + 60)
    }

    @Test("Swung round, the block shows its side: it covers more than the same picture flat, swung the same")
    func showsItsSide() throws {
        let store = ImageStore()
        let swing = LayerTurn3D(rotationY: 55)
        let (solid, _) = Self.document(store: store, depth: 120, turn: swing)
        let (flat, _) = Self.document(store: store, depth: nil, turn: swing)
        let block = coverage(try Self.draw(solid, store))
        let card = coverage(try Self.draw(flat, store))
        #expect(block.count > card.count * 13 / 10, "block \(block.count), card \(card.count)")
    }

    @Test("Deeper is more block: the same turn at twice the depth covers more")
    func depthCounts() throws {
        let store = ImageStore()
        let turn = LayerTurn3D(rotationX: 20, rotationY: 40)
        let shallow = coverage(try Self.draw(Self.document(store: store, depth: 20, turn: turn).0, store))
        let deep = coverage(try Self.draw(Self.document(store: store, depth: 140, turn: turn).0, store))
        #expect(deep.count > shallow.count * 11 / 10, "\(shallow.count) -> \(deep.count)")
    }

    @Test("Words extrude: a headline is drawn as letters with clear space between them")
    func wordsExtrude() throws {
        let store = ImageStore()
        var text = TextContent(string: "I I", fontSize: 160)
        text.colorHex = "#FF8800"
        var layer = Layer(name: "Words", content: .text(text), frame: CGRect(x: 150, y: 100, width: 300, height: 200))
        let flatDoc = PhotonzDocument(canvasSize: CGSize(width: 600, height: 400), layers: [layer])
        let flat = coverage(try Self.draw(flatDoc, store))
        layer.extrusion = Extrusion(depth: 30, bevel: 3, finish: .gloss)
        var doc = PhotonzDocument(canvasSize: CGSize(width: 600, height: 400), layers: [layer])
        doc.light = SceneLight()
        let px = try Self.draw(doc, store)
        let solid = coverage(px)
        // About the ink the words have, drawn where they are (thin letters left of
        // the camera show their right sides, so a little more).
        #expect(solid.count > flat.count * 7 / 10 && solid.count < flat.count * 16 / 10, "\(flat) vs \(solid)")
        #expect(abs(solid.minX - flat.minX) < 12 && abs(solid.maxX - flat.maxX) < 12, "\(flat) vs \(solid)")
        // The gap between the two letters stays clear through its middle.
        let middle = (flat.minX + flat.maxX) / 2
        var gapClear = false
        for x in (middle - 10)...(middle + 10) {
            if (150..<250).allSatisfy({ px.alpha(x, $0) < 40 }) { gapClear = true }
        }
        #expect(gapClear)
    }

    @Test("Changing the words rebuilds the block; drawing it again does not")
    func rebuildsOnChange() throws {
        let store = ImageStore()
        var layer = Layer(name: "Words", content: .text(TextContent(string: "I", fontSize: 160)),
                          frame: CGRect(x: 150, y: 100, width: 300, height: 200))
        layer.extrusion = Extrusion(depth: 30, bevel: 0, finish: .matte)
        var doc = PhotonzDocument(canvasSize: CGSize(width: 600, height: 400), layers: [layer])
        let one = coverage(try Self.draw(doc, store))
        let again = coverage(try Self.draw(doc, store))
        #expect(one.count == again.count)
        doc.updateLayer(id: layer.id) { $0.content = .text(TextContent(string: "III", fontSize: 160)) }
        let three = coverage(try Self.draw(doc, store))
        #expect(three.count > one.count * 2, "\(one.count) -> \(three.count)")
    }

    @Test("Brought forward, a solid casts its shadow on the card behind it")
    func castsAShadow() throws {
        let store = ImageStore()
        let (doc, layer) = Self.document(store: store, depth: 40, turn: LayerTurn3D(depth: 120), back: true)
        let px = try Self.draw(doc, store)
        var flatDoc = doc
        flatDoc.updateLayer(id: layer.id) { $0.isVisible = false }
        let bare = try Self.draw(flatDoc, store)
        var darker = 0
        for y in stride(from: 0, to: 400, by: 2) { for x in stride(from: 0, to: 600, by: 2)
        where bare.red(x, y) - px.red(x, y) > 30 && blue(px, x, y) < 200 { darker += 1 } }
        #expect(darker > 500, "\(darker) shaded")
    }

    @Test("An export at twice the size draws the same block at twice the size")
    func exportsAtScale() throws {
        let store = ImageStore()
        let (doc, _) = Self.document(store: store, depth: 60, turn: LayerTurn3D(rotationY: 30))
        let one = coverage(try Self.draw(doc, store))
        let two = coverage(Pixels(try #require(DocumentRenderer().render(doc, store: store, scale: 2))))
        let ratio = Double(two.count) / Double(one.count)
        #expect(abs(ratio - 4) < 0.3, "ratio \(ratio)")
    }
}
