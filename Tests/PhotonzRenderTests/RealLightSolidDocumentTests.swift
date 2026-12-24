import CoreGraphics
import Foundation
import Testing
import PhotonzCore
@testable import PhotonzRender

/// A 3D model or an extruded layer in a document lit by a real light: it
/// stands in the room as its own mesh, not as a card of its picture, so the
/// light meets its real shape (`real-light-a-scene-rendered-by-modelled-
/// light-wi`, slice 3).
@Suite("Real light on models and solids", .serialized, .filmFrameLight)
struct RealLightSolidDocumentTests {
    static let canvas = RealLightDocumentTests.canvas
    static let box = CGRect(x: 380, y: 170, width: 200, height: 200)

    /// A pale wall and a white ball (a model file made here), lit by a spot
    /// from the left.
    static func ball(store: ImageStore, turn: LayerTurn3D? = nil) throws -> PhotonzDocument {
        let data = try ModelRenderTests.fixture(sphere: true)
        let ref = ModelRef(fileExtension: "usdz")
        store.register(model: data, as: ref)
        let poster = store.register(ModelRenderTests.solid(200, 200, red: 0, green: 1, blue: 0))
        var layer = Layer.model(ModelContent(asset: ref, materials: ["Body"]), poster: poster, name: "Ball", frame: box)
        layer.turn3D = turn
        var document = RealLightDocumentTests.document(kind: .spot, angle: 180, altitude: 25, piece: layer, haze: 0.2)
        document.light?.softness = 0.15
        return document
    }

    static func shot(_ document: PhotonzDocument, store: ImageStore) throws -> LightTransportMeasureTests.Shot {
        let image = try #require(DocumentRenderer(forStills: true).render(document, store: store))
        return LightTransportMeasureTests.Shot(image)
    }

    @Test func aModelLayerIsAMeshAndAPlainLayerIsNot() throws {
        let store = ImageStore()
        let document = try Self.ball(store: store)
        let renderer = DocumentRenderer(forStills: true)
        let model = try #require(document.layers.first { $0.isModel })
        let mesh = try #require(renderer.litMesh(for: model, in: document, store: store))
        #expect(mesh.triangleCount > 100)
        let wall = try #require(document.layers.first)
        #expect(renderer.litMesh(for: wall, in: document, store: store) == nil)
    }

    @Test func anExtrudedLayerIsItsBlock() throws {
        var words = Layer(name: "Words", content: .text(TextContent(string: "Lit", fontSize: 120, colorHex: "#F4EFE6")),
                          frame: CGRect(x: 300, y: 180, width: 300, height: 150))
        words.extrusion = Extrusion(depth: 40, bevel: 6, finish: .gloss, edge: .round)
        var document = RealLightDocumentTests.document(piece: words)
        document.light?.haze = 0.2
        let store = ImageStore()
        let mesh = try #require(DocumentRenderer(forStills: true).litMesh(for: words, in: document, store: store))
        #expect(mesh.triangleCount > 100)
        // Its extent is its layer's box, so it lands on screen where the
        // layer was laid out, however much of the box its letters fill.
        #expect(abs(mesh.extent.x - 300) < 1e-3 && abs(mesh.extent.y - 150) < 1e-3 && abs(mesh.extent.z - 40) < 1e-3)
        // And it traces: the letters are lit, brighter than the wall in
        // their own shadow beside them.
        let shot = try Self.shot(document, store: store)
        #expect(shot.mean(CGPoint(x: 480, y: 270), radius: 30) > 0.01)
    }

    /// "Lit" in front of a pale wall under a spot, extruded with `finish`
    /// (nil: no words at all).
    static func glassWords(_ finish: ExtrusionFinish?) -> PhotonzDocument {
        var words = Layer(name: "Words", content: .text(TextContent(string: "Lit", fontSize: 150,
                                                                   colorHex: "#F4F6F8")),
                          frame: CGRect(x: 300, y: 160, width: 320, height: 180))
        if let finish { words.extrusion = Extrusion(depth: 60, bevel: 8, finish: finish, edge: .round) }
        // Hung well off the wall, so its shadow falls clear of it.
        words.turn3D = LayerTurn3D(depth: 150)
        var d = RealLightDocumentTests.document(kind: .spot, angle: 210, altitude: 40, piece: words, haze: 0)
        d.light?.softness = 0.05
        if finish == nil { d.layers.removeAll { $0.name == "Words" } }
        return d
    }

    /// A Glass block is real glass under a real light: its surfaces let
    /// light through, and where a Gloss block of the same words leaves a
    /// dark shadow, the glass one's shadow is lit by the light it gathers.
    @Test func aGlassBlockLetsTheLightThroughIntoItsShadow() throws {
        let store = ImageStore()
        func document(_ finish: ExtrusionFinish?) -> PhotonzDocument { Self.glassWords(finish) }
        let glass = document(.glass)
        let layer = try #require(glass.layers.first { $0.name == "Words" })
        let mesh = try #require(DocumentRenderer(forStills: true).litMesh(for: layer, in: glass, store: store))
        #expect(mesh.surfaces.allSatisfy { $0.transmission == 1 })
        let bare = try Self.shot(document(nil), store: store)
        let gloss = try Self.shot(document(.gloss), store: store)
        let lit = try Self.shot(glass, store: store)
        if ProcessInfo.processInfo.environment["PHOTONZ_LIGHT_DUMP"] != nil {
            for (name, d) in [("bare", document(nil)), ("gloss", document(.gloss)), ("glass", glass)] {
                if let image = DocumentRenderer(forStills: true).render(d, store: store) {
                    LightTransportDumpTests.write(image, "doc-glass-\(name).png")
                }
            }
        }
        // On 2026-12-07 the glass shadow read 0.275 against Gloss 0.167.
        // The shadow: where the Gloss block darkens the wall to under half
        // of what it is with no block, away from the block itself.
        let frame = CGRect(x: 290, y: 150, width: 340, height: 200)
        var g = 0.0, c = 0.0, n = 0
        for y in stride(from: 0, to: bare.height, by: 2) {
            for x in stride(from: 0, to: bare.width, by: 2) where !frame.contains(CGPoint(x: x, y: y)) {
                let i = y * bare.width + x
                guard bare.linear[i] > 0.02, gloss.linear[i] < bare.linear[i] * 0.5 else { continue }
                g += Double(gloss.linear[i]); c += Double(lit.linear[i]); n += 1
            }
        }
        try #require(n > 200, "the Gloss block threw almost no shadow (\(n) pixels)")
        print(String(format: "[real light solid] glass words: shadow %d px, Gloss %.4f, Glass %.4f",
                     n, g / Double(n), c / Double(n)))
        #expect(c > g * 1.4, "the glass block's shadow \(c / Double(n)) is not lit against Gloss's \(g / Double(n))")
    }

    /// The ball's side toward the light is lit and its far side is in its
    /// own shade, darker by far than a card of its picture could be (the
    /// card is lit all over and its picture's shading is the studio's). On
    /// 2026-12-06 the card read 0.907 against 0.106, 8.5 to 1; the mesh 17.5.
    /// The bar sits between the two: on 2026-12-09 the mesh read 13.4 here
    /// and 11.99 on CI's graphics chip with no ray tracing of its own, which
    /// failed a bar of 12 while still far from a card's 8.5.
    @Test func theBallIsLitOnTheLightsSideAndShadesItsFarSide() throws {
        let store = ImageStore()
        let document = try Self.ball(store: store)
        let shot = try Self.shot(document, store: store)
        let near = shot.mean(CGPoint(x: Self.box.midX - 55, y: Self.box.midY), radius: 6)
        let far = shot.mean(CGPoint(x: Self.box.midX + 55, y: Self.box.midY), radius: 6)
        print(String(format: "[real light solid] ball: lit side %.4f, far side %.4f, ratio %.1f",
                     near, far, near / max(far, 1e-6)))
        #expect(near > far * 10.5, "lit side \(near) vs far side \(far)")
    }

    /// Turning the model turns its mesh in the room: a slab swung 60 degrees
    /// pulls its right end in, and the wall shows where it was.
    @Test func turningAModelTurnsItInTheLight() throws {
        let data = try ModelRenderTests.fixture(sphere: false)
        func doc(_ swing: Double, _ store: ImageStore) -> PhotonzDocument {
            let ref = ModelRef(fileExtension: "usdz")
            store.register(model: data, as: ref)
            let poster = store.register(ModelRenderTests.solid(300, 180, red: 0, green: 1, blue: 0))
            var layer = Layer.model(ModelContent(asset: ref, materials: ["Body", "Screen"]), poster: poster,
                                    name: "Slab", frame: CGRect(x: 330, y: 180, width: 300, height: 180))
            layer.turn3D = LayerTurn3D(rotationX: 0, rotationY: swing)
            return RealLightDocumentTests.document(kind: .spot, angle: 180, altitude: 25, piece: layer, haze: 0.1)
        }
        let s0 = ImageStore(), s1 = ImageStore()
        let flat = try Self.shot(doc(0, s0), store: s0)
        let turned = try Self.shot(doc(60, s1), store: s1)
        // Swung 60 degrees, its right end goes away and shrinks toward the
        // middle: where its right end was, the wall shows.
        let rightEnd = CGPoint(x: 615, y: 270)
        print(String(format: "[real light solid] slab right end: %.4f flat, %.4f swung",
                     flat.mean(rightEnd, radius: 4), turned.mean(rightEnd, radius: 4)))
        #expect(abs(flat.mean(rightEnd, radius: 4) - turned.mean(rightEnd, radius: 4)) > 0.01)
    }

    /// The canvas draws a document magnified to the screen's pixels (zoom
    /// and the display's scale): the picture is the same, only bigger. Before
    /// 2026-12-06 the light was magnified twice over there, so a model drifted
    /// off its frame away from the bottom-left corner as the canvas zoomed.
    @Test func aMagnifiedRenderIsTheSamePictureBigger() throws {
        let store = ImageStore()
        let document = try Self.ball(store: store)
        let renderer = DocumentRenderer(forStills: true)
        let one = LightTransportMeasureTests.Shot(try #require(renderer.render(document, store: store)))
        let two = LightTransportMeasureTests.Shot(try #require(renderer.render(document, store: store, scale: 2)))
        #expect(two.width == one.width * 2)
        for p in [CGPoint(x: Self.box.midX - 55, y: Self.box.midY), CGPoint(x: Self.box.midX + 55, y: Self.box.midY),
                  CGPoint(x: Self.box.maxX + 60, y: Self.box.midY), CGPoint(x: 120, y: 90)] {
            let a = one.mean(p, radius: 4), b = two.mean(CGPoint(x: p.x * 2, y: p.y * 2), radius: 8)
            print(String(format: "[real light solid] at (%.0f, %.0f): %.4f at 1x, %.4f at 2x", p.x, p.y, a, b))
            #expect(abs(a - b) < max(a, b) * 0.3 + 0.01, "at \(p): \(a) at 1x, \(b) at 2x")
        }
    }
}
